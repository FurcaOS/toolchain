## Context

The JIT compiler of `furca-emu` (emulator design §7.6) translates hot code while a program runs, and forgets it at the end. The toolchain starts the emulator once per module with the same image, so the same units are compiled again and again.

A throwaway prototype, which dumped and reloaded the native code without any checks, was measured on 2026-12-24 on an Apple M3 Pro. The numbers are CPU seconds of the emulator, medians of three runs, while other jobs were running on the computer:

| Task | Without a cache | of that, compiling | Warm cache | Less |
|---|---|---|---|---|
| compile `text.furca` | 0.175 | 0.042 | 0.119 | 32 % |
| compile `text.furca`, cache from `resolve.furca` | 0.175 | 0.042 | 0.112 | 36 % |
| compile `token.furca` | 0.181 | 0.033 | 0.139 | 23 % |
| compile `token.furca`, cache from `resolve.furca` | 0.181 | 0.033 | 0.133 | 27 % |
| compile `resolve.furca` | 1.57 | 0.097 | 1.36 | 13 % |
| link the linker (one run each) | 3.84 | 0.021 | 3.81 | 1 % |

- More is saved than the time for compiling, because code need not become hot in the interpreter first.
- Loading took 3 to 9 ms, with the comparison of the whole ROM of 165535 quads (5.3 MB).
- One cache that grew over all 81 modules of the toolchain reached 15.0 MB of native code and hardly grew after the first 40. The region holds 16 MiB.
- Writing a file of 18 MB took 3 ms.

What the prototype did not check: that the results are the same, anything about damaged files, Linux, and a Raspberry Pi.

Native code is easy to move. It has no address of the host: it branches relative to itself, also to the shared code at the start of the region, and finds RAM, ROM, the table of entries and the one function that it calls through `NativeState`. Its constants are words of the virtual machine, offsets in ROM, positions in the cost table, and the layout of the emulator's structs.

## Goals / Non-Goals

**Goals:**

- With a warm cache, compiling `text.furca` and `token.furca` takes at least 20 % less CPU time, and `resolve.furca` at least 8 % less.
- A run that finds nothing in the cache and fills it takes at most 5 % or 20 ms longer than one without a cache, whichever is more.
- Same results as with the interpreter, whatever the cache holds, as long as only the user can write to it.
- A cache can never make a run fail.

**Non-Goals:**

- Protection against somebody who can already write the user's files, and thus their programs.
- Independence of builds, or cache files that are portable between computers.
- Gains for long runs.

## Decisions

### D1: Keep the region as it is

The file holds the used part of the code region from its start, including the shared code, and for each unit its ROM quad, its offset in the region and its shortest path; the cost table; and what was learned: which instructions are left to the interpreter and how often each made native code retreat. Loading copies the code to the start of the empty region and enters the units into the table. Nothing is relocated, because every offset stays the same.

The code is copied into the same memory as compiled code (`CodeMemory::write`), so that no page is ever writable and executable at once.

*Alternatives:* storing units one by one would allow leaving out dead ones, such as units that were compiled again, but needs their branches to the shared code patched; the dead part was small enough. Mapping the file as executable would save 1 or 2 ms, but macOS runs only signed files that way.

### D2: The ROM itself is the key

Native code rests on the instructions and constants of ROM and on the ranges of the loaded files. The file therefore contains a copy of the ROM and the ranges, and loading compares them completely. A fast 64-bit hash of them only names the file, so a collision is a miss, not a wrong result.

The first native entry point is the moment to look, because the loader is then done with everything that the program needs at its start. When ROM changes later, all native code is dropped as today; the run then neither looks again nor writes.

*Alternatives:* the hash of the image file misses libraries and the order in which files were loaded. A cryptographic hash instead of the copy would make files a third smaller, but hashing 5 MB without the optional instructions of ARMv8, which a Raspberry Pi 3 and 4 lack, would take a good part of what the cache saves.

### D3: Only the same build

The layout of `NativeState` and `DecodedInstr`, the registers, and the meaning of the code change with the emulator. A version number raised by hand would be forgotten once, and the result would be wrong code. The file therefore names the build by the id that the linker makes from the content of the executable: `LC_UUID` on macOS and the GNU build id on Linux, both read from the loaded program, not from the file on disk, which may have been replaced. The build passes `--build-id` on Linux. An emulator without an id uses no cache.

The settings that change the code or its size, such as `jit_code_limit`, are in the file too.

### D4: Trust

Loading native code from a file means executing it on the host, outside the sandbox of the virtual machine. A checksum finds damage but no intention, so what counts is who can write the file:

- DIR and the file must belong to the effective user, and neither the group nor others may write to them. The checks use the open descriptors; the file is opened relative to the directory with `O_NOFOLLOW`, and must be a regular file with a single link.
- DIR must not lie inside a directory of `--fs`, nor such a directory inside DIR. Otherwise a program in the emulator could write native code for the next run. The directories themselves are compared, by device and inode, on the way up from each to the root, so links and spellings do not matter; canonical paths would miss a second spelling on file systems that ignore case (changed during the implementation). This matters: `furca-compile` gives the compiler the deepest directory that holds all its inputs and outputs, which may be the home directory.
- That comparison covers only the current run. In an earlier one, without a cache, a program may have had DIR within reach and written a file with a valid checksum. So the file-system device never opens or creates a file named `furca-*.jit*`, in any run (added after a security review). A marker in DIR would not help against files that were there before DIR became a cache directory.
- On macOS an access control list can let others write without showing in the mode, so one that allows anything is refused; entries that deny are common and harmless. On Linux the group bits of the mode cover such lists.
- Files are created with mode 0600.

When one of these conditions fails, the run goes on without the cache, and `--stats` says why. It is no usage error, because the script chooses the `--fs` directory and not the user. A DIR that does not exist is one, as for `--fs`; the tool does not create it.

*Alternative:* signing the files with a key of the user protects nothing, because whoever can write the files can read the key.

### D5: Check before use

The file starts with a header: magic, format, build id, settings, the sizes of the parts, and a 64-bit checksum of everything. Loading checks the size of the file against the header before it allocates, the checksum, and that each unit starts within the code at a multiple of 4, each quad is in ROM, and each length is in its limits. Then it takes over all or nothing. Any failure is a miss, and the run may replace the file.

The checksum covers accidents: a full disk, a crash, a bad sector. It is computed word by word and must stay below 2 ms for 20 MB; if that is not reached, only the code and the tables are covered, since the ROM is compared anyway.

### D6: Writing

A run writes at its end, after the run loop has returned, whatever the reason was. It writes a temporary file in DIR and renames it, so a reader sees the old file or the new one, never a part. Runs at the same time do not wait for each other: the last one wins, and what the others compiled is lost until a later run compiles it again.

Warm runs still compile 30 to 140 units, mostly units compiled again without an instruction that retreats. So that not every run writes, one writes only if there was no file or if the code grew by at least a sixteenth. A run whose native code was dropped, because the region was full or ROM changed, does not write.

A failure to write is not an error of the run; `--stats` reports it. A run that is killed may leave its temporary file; the next run that writes deletes those older than an hour.

### D7: Room

The region grows from 16 to 32 MiB. It is only address space until it is used. The toolchain needs 15 MB for its 81 modules without the optimizer, and a cache that fills the region would make a warm run slower than a cold one, because everything is dropped when it is full. Therefore no file is written with more than three quarters of the limit.

### D8: Deleting old files

Every new build of a program or of the emulator makes a new file of 10 to 20 MB. After writing, a run deletes the files of the cache that were used least recently, until 16 are left. Only files whose names have the cache's own form are touched. Loading a file sets its modification time.

### D9: Where the code goes

`ufork_core` gets two functions in `NativeCompiler`, to hand out the region and to take it over, and the machine collects and restores the entries. The file format and all rules of D3 to D8 are in a new source file of `ufork_jit`. The machine calls an interface for it at its first native entry point, so the core knows no files.

### D10: Measure early

The order of the tasks gives a working cache with the comparison of the ROM and the checksum first, before the rules for writing and deleting. If the goals are not met then, the work stops and the result is reported.

Measured on 2026-12-25 with the finished cache on an Apple M3 Pro, while the desktop was in use; CPU seconds of the emulator, medians of 15 runs in turns:

| Task | Without a cache | Cold | Warm | Less | Goal |
|---|---|---|---|---|---|
| compile `text.furca` | 0.182 | 0.186 | 0.118 | 35 % | 20 %, met |
| compile `token.furca` | 0.194 | 0.195 | 0.143 | 26 % | 20 %, met |
| compile `resolve.furca` | 1.511 | 1.508 | 1.397 | 7.5 % | 8 %, **missed** |

- The median of the 15 paired differences of `resolve` is 7.9 %. Two earlier series of three runs gave 10 % and 7.7 %, and one of 15 that also counted the shell around the emulator 7.4 %.
- Decision: the 7.5 % of `resolve` were accepted, because the option is off by default and mainly helps short runs, which exceed their goals.
- A cold run takes at most 4 ms longer: met.
- The checksum takes 0.9 ms for 20 MiB.

## Risks / Trade-offs

- [Wrong native code runs because the key misses something] → D2 and D3 compare everything that the compiler reads; tests run the generated programs with a cold and a warm cache against the interpreter; a fuzz target changes bytes of a file with a corrected checksum only outside the code, since changed code cannot be made safe.
- [A program escapes its sandbox through the cache] → D4, with tests for each condition.
- [The user passes a directory that others can write] → D4 refuses it.
- [Bugs depend on earlier runs and are hard to repeat] → `--stats` shows how many units came from the cache; without the option nothing changes; deleting the directory resets everything.
- [Gains are smaller on a quiet computer or with the checks] → D10.
- [On a Raspberry Pi reading 18 MB from an SD card takes longer than compiling] → not measured; the option is off by default, and `verify-emulator-platforms` measures there. The page cache helps from the second run on.
- [The cache takes up to 16 times 20 MB on disk] → documented; D8.

## Migration Plan

The option is new and off by default. Removing it again leaves nothing behind but the files in the user's directory. The change is implemented after `allow-native-code-with-several-handlers` is merged.

## Open Questions

- Should `furca-compile` use a cache by itself later? It would need a directory outside its `--fs` directory, or a narrower one. This is left out until the gain on a quiet computer is known.
- Is a sixteenth the right growth for writing again? Yes: over all modules of the toolchain one cache was written three times, and not at all in a second pass; its file has 20.3 MB.
