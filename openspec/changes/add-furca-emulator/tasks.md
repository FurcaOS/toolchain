## 1. Project skeleton

- [x] 1.1 Create `emu/CMakeLists.txt` (CMake 3.25, `CXX_STANDARD 23`, no extensions) with the targets `ufork_word` (interface), `ufork_elf`, `ufork_core`, `ufork_loader`, `ufork_devices` and `furca-emu`, one placeholder source each
- [x] 1.2 Add `emu/CMakePresets.json` with `dev` (ASan, UBSan, `-Wall -Wextra -Wpedantic -Werror`) and `release`
- [x] 1.3 Verify that `cmake --preset dev && cmake --build --preset dev` succeeds

## 2. Toolchain presets and test framework

- [x] 2.1 Add `emu/cmake/aarch64-linux-gnu.cmake` and the presets `aarch64-cross` and `fuzz` (Clang, libFuzzer)
- [x] 2.2 Fetch Catch2 v3 with `FetchContent`, add one test executable per library under `emu/tests/`, registered with `ctest`
- [x] 2.3 Add a smoke test and verify that `ctest --preset dev` passes

## 3. CI and style

- [x] 3.1 Add `emu/.clang-format` and `emu/.clang-tidy` with the `cppcoreguidelines-*`, `bugprone-*` and `performance-*` checks
- [x] 3.2 Add `.github/workflows/emulator.yml`: build and test with the `dev` preset on x86-64 Linux, AArch64 Linux and macOS, plus a format check and `clang-tidy`
- [x] 3.3 Add the AArch64 fallback job: cross-build with `aarch64-cross` and run the tests under `qemu-user`

## 4. Words

- [x] 4.1 Implement `Word` and `Quad` in `include/ufork/word.hpp` with the encodings of fixnums, ROM pointers, RAM pointers and capabilities, and type predicates
- [x] 4.2 Define the reserved ROM constants (`#?` to `FREE_T`) and the error codes `E_OK` to `E_ABORT` of `lib.rs`
- [x] 4.3 Test the encodings, including −1, −2^62, 2^62 − 1, the capability of offset 6, and the never-made patterns

## 5. Fixnum arithmetic

- [x] 5.1 Implement `add`, `sub` and `mul` on `std::uint64_t` with sign extension from bit 62
- [x] 5.2 Implement Euclidean `div` with quotient and remainder, `#?` for 0, and −2^62 ÷ −1
- [x] 5.3 Test overflow at both ends of the range, −7 div 2, and division by 0

## 6. Shifts and rotations

- [x] 6.1 Implement `lsl`, `lsr`, `asr`, `rol` and `ror` on 63 bits with direct computation for any count
- [x] 6.2 Port `core.rs`'s per-bit `bitsr` as a test oracle and compare all five for counts 0 to 130 on edge values
- [x] 6.3 Test the counts 63 and 2^40, and `ror` of +1 by 1

## 7. ELF: byte reader and errors

- [x] 7.1 Implement `ByteReader` over `std::span<const std::byte>` with checked little-endian reads and overflow-safe range checks
- [x] 7.2 Define `LoadError` (kind, message, optional file offset) and its printing
- [x] 7.3 Test reads at the end of the span and a range whose end overflows 64 bits

## 8. ELF: header and program headers

- [x] 8.1 Parse and check the ELF header: class, data, version, machine 0x5546, flags, `ET_EXEC` or `ET_DYN`, with errors for `ET_REL` and `ELFCLASS32`
- [x] 8.2 Parse the program header table with bounds checks
- [x] 8.3 Test the header scenarios of the `ufork-elf-reading` spec and a file truncated inside the program headers

## 9. ELF: notes

- [x] 9.1 Parse `PT_NOTE` entries with alignment and bounds checks
- [x] 9.2 Decode `NT_GNU_BUILD_ID`, `NT_FURCA_TARGET` and `NT_FURCA_DEVICES`, rejecting descriptors of the wrong size
- [x] 9.3 Test a 6-byte devices descriptor and an empty devices note

## 10. ELF: static symbols

- [x] 10.1 Read the section header table when present, find `.symtab` and its string table
- [x] 10.2 Provide symbol lookup by address (nearest preceding symbol)
- [x] 10.3 Test a file without section headers and a lookup between two symbols

## 11. ELF: dynamic section

- [x] 11.1 Parse `PT_DYNAMIC` entries: `DT_NEEDED`, `DT_HASH`, `DT_SYMTAB`, `DT_STRTAB`, `DT_STRSZ`, `DT_SYMENT`, `DT_RELA*`, `DT_RELR*`, `DT_FLAGS`, `DT_FLAGS_1`, `DT_UFORK_MODULES*` and the needed-modules entries
- [x] 11.2 Map dynamic addresses to file offsets through the non-executable `PT_LOAD`, and check that each table lies inside it
- [x] 11.3 Test a `DT_RELA` past the end of its segment

## 12. ELF: dynamic tables

- [x] 12.1 Parse `.dynsym` with `.dynstr`, including `STT_UFORK_ATOM` and `STT_UFORK_TAGS`
- [x] 12.2 Parse `.rela.dyn` entries (offset, type, symbol, addend)
- [x] 12.3 Parse `.furca.modules` and `.furca.needed` as addendum §8 defines them

## 13. ELF: RELR

- [x] 13.1 Implement 64-bit `DT_RELR` decoding into a list of offsets
- [x] 13.2 Test the example entries 0x18 and 0x0000811101991111, a leading bitmap, and an empty table

## 14. Test writer: static images

- [x] 14.1 Implement the writer for 64-bit `ET_EXEC` files: header, `PT_LOAD`, notes, optional `.symtab` and section headers
- [x] 14.2 Test that the reader accepts what the writer writes, with and without `.symtab`

## 15. Golden static image

- [x] 15.1 Build the 45 quads of the hello image of base §10.4 in a test fixture, from base §10.2 and §10.4
- [x] 15.2 Test the segment offset 0xc0, size 0x5a0, notes at 0x660, `e_entry` 0x200, and the bytes of the entry quad and q6
- [x] 15.3 Add the variant with an empty devices note

## 16. Test writer: dynamic objects

- [x] 16.1 Extend the writer to `ET_DYN`: two `PT_LOAD`s, `PT_DYNAMIC`, `.dynsym`, `.dynstr`, `.hash`, `.rela.dyn`, `.relr.dyn`, Furca tables, `DT_NEEDED`
- [x] 16.2 Build the program of addendum §12 as a fixture and test `DT_RELASZ` 48, `DT_RELRSZ` 16, the RELR words and the two relocations

## 17. Machine memory

- [x] 17.1 Implement `Machine` with `Config`, ROM and RAM as `std::vector<Quad>`, the reserved ROM quads and the reserved RAM of `vm.md`
- [x] 17.2 Implement the bounds-checked accessors that give `E_BOUNDS`, and a ROM write interface used only by loaders
- [x] 17.3 Test the reserved quads and an out-of-bounds read

## 18. Allocation

- [x] 18.1 Implement allocation from the free list of the memory descriptor, with RAM growth up to `ram_max` and `E_NO_MEM`
- [x] 18.2 Test growth with `ram_init` 32 and exhaustion at `ram_max`
- [x] 18.3 Add a test-only mode that grows RAM on every allocation, for the sanitizer build

## 19. Test builder and stacks

- [x] 19.1 Implement `QuadBuilder` for tests: instructions by name, labels, and ROM writes into a machine
- [x] 19.2 Implement the continuation and stack representation of `core.rs`, with pop of an empty stack giving `#?`
- [x] 19.3 Test push and pop through the builder

## 20. Instruction decoding

- [x] 20.1 Read `core.rs` at commit `9401339` and record whether qualifier and index operands are whole fixnums or bit fields; note the answer in `design.md`
- [x] 20.2 Implement decoding of `#instr_t` quads into op-code and operand, with `E_NOT_EXE` for other quads and `E_BOUNDS` for unknown op-codes or qualifiers (as `core.rs`; see 20.1)
- [x] 20.3 Test a `#pair_t` quad as code and `end -1` decoding to abort

## 21. Immediate instructions

- [x] 21.1 Implement `debug`, `jump`, `push`, `if`, `typeq`, `eq` and `assert` as `core.rs` does
- [x] 21.2 Test each, including `assert` failure and `typeq` on each word type

## 22. Stack instructions

- [x] 22.1 Implement `pick`, `roll`, `dup` and `drop` with positive and negative operands
- [x] 22.2 Test them, including underflow giving `#?`

## 23. Pair and quad instructions

- [x] 23.1 Implement `pair`, `part`, `nth` and `quad` with their operand ranges
- [x] 23.2 Test them, including `nth` past the end of a list and `quad` on a non-quad

## 24. ALU and comparison

- [x] 24.1 Implement `alu` with the qualifiers of base §4.1 on the arithmetic of groups 5 and 6, and `#?` for non-fixnum operands
- [x] 24.2 Implement `cmp` with its six qualifiers
- [x] 24.3 Test the scenarios of the 63-bit arithmetic requirement through instructions

## 25. Dictionaries

- [x] 25.1 Implement `dict has`, `get`, `add`, `set` and `del` as `core.rs` does
- [x] 25.2 Test each, including `get` of a missing key

## 26. Deques

- [x] 26.1 Implement `deque new`, `empty`, `push`, `pop`, `put`, `pull` and `len`
- [x] 26.2 Test each, including `pop` and `pull` on an empty deque

## 27. Messages and state

- [x] 27.1 Implement `msg` and `state` with their index operands
- [x] 27.2 Test them on lists and on non-list values

## 28. Sponsor instructions

- [x] 28.1 Implement `sponsor new`, `memory`, `events`, `cycles`, `reclaim`, `start` and `stop`
- [x] 28.2 Implement quota charging per instruction, allocated quad and dispatched event as `core.rs` charges
- [x] 28.3 Test depletion of each quota setting its signal

## 29. Actor instructions and transactions

- [x] 29.1 Implement `actor send`, `post`, `create`, `become` and `self` with effects held in the transaction
- [x] 29.2 Implement `end commit`, `end abort` and `end stop`
- [x] 29.3 Test that abort discards a send and a become

## 30. Scheduler

- [x] 30.1 Implement the event queue, the continuation queue and actor inboxes as `scheduler.md` and `core.rs` define them
- [x] 30.2 Implement event dispatch creating a continuation for an idle actor
- [x] 30.3 Test two actors exchanging messages in order

## 31. Suspension and the root sponsor

- [x] 31.1 Implement the waiting queues of suspended sponsors, as `sponsor.md` describes
- [x] 31.2 Implement `Refill::Always` and `Refill::Never` for the root sponsor
- [x] 31.3 Test a runaway loop returning `E_CPU_LIM` under `Refill::Never`

## 32. Run loop and audit

- [x] 32.1 Implement `run_loop(limit)` with the step limit and the recorded stop reason
- [x] 32.2 Implement `set_audit_fn`, called for each abort with reason, actor and event
- [x] 32.3 Test the idle return, the step limit and an audited abort

## 33. Ported Rust tests, part 1

- [x] 33.1 List the unit tests of `vm/rs` at commit `9401339` and mark those that depend on the fixnum width
- [x] 33.2 Port the instruction-level cases to Catch2 through `QuadBuilder`

## 34. Ported Rust tests, part 2

- [x] 34.1 Port the scheduler, sponsor and collector cases
- [x] 34.2 Record the width-dependent cases with their 64-bit expectations

## 35. Garbage collector

- [x] 35.1 Implement mark from the roots of `vm.md` and sweep into the free list
- [x] 35.2 Run the collector between transactions below the free threshold, and before `run_loop` returns
- [x] 35.3 Test that an unreachable actor is collected and that the growth mode never collects mid-instruction

## 36. Device interface

- [x] 36.1 Implement `Device`, `DeviceContext`, `install_device`, and device actors whose code is their key
- [x] 36.2 Route events to devices' handlers, collect host work through `pending()` and a queue, and call `drop_proxy` from the sweep
- [x] 36.3 Test a stub device receiving a message without instructions running

## 37. Debug device

- [x] 37.1 Implement the value printer: signed fixnums, atoms by name, constants, lists in parentheses, other values by address
- [x] 37.2 Implement the debug device on standard error, with an injectable stream for tests
- [x] 37.3 Test `#hello` and `(+1 +2 +3)`

## 38. Static loader: checks

- [x] 38.1 Implement `load_image` steps 1 to 3: header, `e_entry` 0x200, segments, target note with machine 3 and capacity, devices installed
- [x] 38.2 Test each check with a file broken on purpose

## 39. Static loader: copy, validate and boot

- [x] 39.1 Copy the segment into ROM, compare the reserved quads, validate every word, and require an instruction at quad 16
- [x] 39.2 Boot: bootstrap actor, boot-message dictionary of granted devices, bootstrap event under the root sponsor; reject a second image
- [x] 39.3 Test the broken-file scenarios, then that the hello image sends `#hello` and the variant without debug aborts with `#pattern,^0017`

## 40. Command line: options

- [x] 40.1 Implement the option parser and `Config` from the options of the `emulator-cli` spec, with their defaults
- [x] 40.2 Print usage and exit with 64 for unknown options, malformed values and `--ram-init` above `--ram-max`
- [x] 40.3 Test the parser on good and bad command lines

## 41. Command line: run and exit status

- [x] 41.1 Implement `furca-emu run` for static images with the core devices installed
- [x] 41.2 Implement the exit statuses 0 to 4, printing the root sponsor's error by name
- [x] 41.3 Implement the abort report with the site by address and `.symtab` symbol
- [x] 41.4 Add end-to-end tests that run the built tool on the golden images

## 42. Command line: info and trace

- [x] 42.1 Implement `furca-emu info` for static images
- [x] 42.2 Implement the disassembler and `--trace`
- [x] 42.3 Test `info` output and a traced `push +1`

## 43. Phase 1 checkpoint

- [ ] 43.1 Verify CI passes on all three platforms
- [ ] 43.2 Build natively on a Raspberry Pi and run the hello image (manual check, noted in the PR)

## 44. Clock

- [x] 44.1 Implement `HostClock` with a monotonic real clock and a virtual clock advancing 1 µs per executed instruction
- [x] 44.2 Implement the clock device of `clock_dev.md`
- [x] 44.3 Test monotonic reads with both clocks

## 45. Timer

- [ ] 45.1 Implement the delayed-message request and the requestor with cancellation of `timer_dev.md`
- [ ] 45.2 Make the run loop wait for the next deadline when idle, and jump the virtual clock to it
- [ ] 45.3 Test a delayed message, a cancelled timer, and a pending timer event surviving a collection

## 46. I/O

- [ ] 46.1 Implement the I/O requestor of `io_dev.md` with `poll` on standard input
- [ ] 46.2 In deterministic mode, read standard input completely before the run
- [ ] 46.3 Test an echo program with injected streams

## 47. Random and blob

- [ ] 47.1 Implement the random device with `getrandom` or `arc4random_buf`, and a seeded generator in deterministic mode
- [ ] 47.2 Implement the blob device of `blob_dev.md` with proxies released through `drop_proxy`
- [ ] 47.3 Test a value in range, seeded reproducibility, a blob round trip, and release after collection

## 48. Deterministic mode

- [ ] 48.1 Wire `--deterministic` and `--seed` through `Config` to the clock, timer, random and I/O devices
- [ ] 48.2 Test that an echo program and a timer program give the same output in two deterministic runs

## 49. Device grants

- [ ] 49.1 Build boot messages from `NT_FURCA_DEVICES`, with `--grant-all` giving all installed devices
- [ ] 49.2 Test the listed-only grant and a missing device refusing to load

## 50. Dynamic loader: state and search

- [ ] 50.1 Implement operating-system mode setup: reserved quads, the first-fit ROM allocator from quad 16, the load map, and the build-id, module, symbol, atom and tag maps
- [ ] 50.2 Implement library search by `DT_NEEDED` as `<name>.so` in the library directories
- [ ] 50.3 Test allocation, exhaustion, and a library not found

## 51. Dynamic loader: files and libraries

- [ ] 51.1 Check headers, segments, `DF_1_PIE` for programs and `e_entry` inside ROM
- [ ] 51.2 Reuse files by build id, load libraries depth first, and report cycles with their path
- [ ] 51.3 Test a shared library loaded once and the cycle `a -> b -> a`

## 52. Dynamic loader: modules

- [ ] 52.1 Reject a module already defined by another file
- [ ] 52.2 Check `.furca.needed` entries against exported modules and their interface hashes
- [ ] 52.3 Test the duplicate-module and stale-interface scenarios

## 53. Dynamic loader: tags and atoms

- [ ] 53.1 Place fixed and placed tag blocks as addendum §6.2 defines them
- [ ] 53.2 Make missing atoms and `#:symbol_t` in the 64-bit form, reusing existing atoms
- [ ] 53.3 Test placement from 2^29, an overlapping fixed block, and a reused atom

## 54. Dynamic loader: relocation

- [ ] 54.1 Apply `.relr.dyn`, then `.rela.dyn` with `R_UFORK_RELATIVE64`, `R_UFORK_VALUE64` and `R_UFORK_TAG64`, resolving symbols in the machine
- [ ] 54.2 Reject other types, undefined symbols, and symbols of the wrong kind
- [ ] 54.3 Validate the relocated range against loaded ROM

## 55. Dynamic loader: all or nothing

- [ ] 55.1 Record every allocation of a call in an undo log and replay it on failure
- [ ] 55.2 Test a failure in the last relocation leaving ROM, atoms, tags, symbols and the load map unchanged

## 56. Dynamic loader: start and golden program

- [ ] 56.1 Record files in the load map and start programs with the behavior *B* + `e_entry` / 32 and their device dictionary
- [ ] 56.2 Add `LoaderOptions` for tests to pin the next base and pre-create atoms
- [ ] 56.3 Test the program of addendum §12 at `^1000` with `#hello` at `^0420`: the four quads of the spec, and `#hello` on the debug device

## 57. Dynamic loader: protocol library

- [ ] 57.1 Write a fixture library with one protocol of three members and a program that uses it
- [ ] 57.2 Test that the program gets the tags 2^29 to 2^29 + 2

## 58. Command line: operating-system mode

- [ ] 58.1 Make `run` enter operating-system mode for `ET_DYN` programs, and implement `os FILE...` and `--lib-path`
- [ ] 58.2 Extend `info` to dynamic files and the abort report to the load map and `.dynsym`
- [ ] 58.3 Test `run hello.so`, a static image in `os`, `info hello.so`, and the report `abort: #pattern at ^1006 (examples.hello + 0x0c0, in examples.hello::boot + 0x0c0)`

## 59. Unloading: marking

- [ ] 59.1 Implement the sorted range table of the load map and the per-file mark bit set during marking
- [ ] 59.2 Test that a ROM pointer in an actor's behavior marks its file

## 60. Unloading: removal

- [ ] 60.1 After the sweep, unload unmarked dynamic files that no loaded file needs, repeating until none is left; keep their tags and atoms; never unload a static image
- [ ] 60.2 Test unloading after the last actor, a needed library kept, a static image kept, and reloading a library that runs the same afterwards

## 61. Decoded-instruction cache

- [ ] 61.1 Implement the per-ROM-quad cache with room for a native-code pointer, filled on first execution, and a `Config` switch
- [ ] 61.2 Clear cache entries for freed ROM ranges
- [ ] 61.3 Run the instruction tests with the cache on and off, and test that a reloaded library never runs stale entries

## 62. Fuzzing

- [ ] 62.1 Add `fuzz/load_fuzz.cpp` calling `load_image` and `load_program` on arbitrary bytes
- [ ] 62.2 Add `fuzz/run_fuzz.cpp` building a ROM of valid words from the input and running it under small quotas
- [ ] 62.3 Run each target for 10 minutes with the `fuzz` preset, fix findings, and add a short fuzz run to CI

## 63. Documentation

- [ ] 63.1 Bring `docs/dev/emulator.md` to draft 1.0: record the decisions P1–P3 and P5–P10, reference base draft 1.2, add exit status 64 and the deterministic I/O rule
- [ ] 63.2 Correct design §7.2's operand decoding to what task 20.1 found, and move the host device out of phase 5
- [ ] 63.3 Add the 64-bit RAM pointer and capability encodings to base §4.1 (P2) and list the decision in base §11
