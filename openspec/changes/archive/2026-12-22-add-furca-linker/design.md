## Context

The compiler (Swift, `compiler/`) writes relocatable objects; `furca-emu` (C++, `emu/`) runs static images and shared objects. Nothing turns objects into images. Base §6 specifies the linker's steps, and addendum §9 how they change for shared objects. The linker is to be written in Furca, so it runs as a uFork program in `furca-emu`, the only machine that runs 64-bit words.

This is the first Furca program of real size. The compiler's code generation has been checked only by golden bytes and has never run. So the work will surface compiler bugs, and the plan must leave room for them.

Facts about Furca and the machine that shape the design:
- Values are fixnums of 63 bits on `os`, pairs, dicts (uFork dicts are linked lists), records and enums. Strings are lists of code points.
- `==` compares pairs by identity, so strings and byte sequences need comparison functions.
- Functions are pure and synchronous. Device requests are asynchronous: `await` splits a handler into continuation actors.
- The blob device holds bytes on the host and gives them out one at a time; the file-system device of uFork moves whole blobs.
- `furca-emu` installs devices at keys 0 to 11 only. uFork serves the file-system device, key 103, as a dynamic device through the host device, key 11.

## Goals / Non-Goals

**Goals:**
- A linker in Furca that implements base §6–§7 and addendum §9, with garbage collection of sections from the root.
- A stage-0 linker in Swift that links the Furca linker once, and a byte-identical fixed point after that.
- A file-system device in `furca-emu`, safe to give to a program: it reaches only the directories that the user names.

**Non-Goals:**
- DWARF, dead code inside a section, IR conversion (base §5.8), a build tool, and speed. See the proposal.

## Decisions

### The linker is a static image that runs in furca-emu

The linker is a program whose `boot` reads the request, does the work, and goes idle. Every step after reading is a pure function over immutable data: collection, symbols, tags, garbage collection, layout, relocation, checks and writing. Only the edges are actors: reading the request, reading files into memory, writing the output, and printing messages. That keeps `await` out of the algorithms and makes them testable as functions.

An alternative was a service actor per step that exchanges messages, as uFork's style favours. Rejected: the steps are sequential and data-heavy, and messages would only add copies and continuations.

### Request on standard input, files through the file-system device

The request is text on standard input, read through the I/O device. It works with UTF-8 code points, which suits text but not bytes. Object files and outputs go through the file-system device, as blobs. The tool is used through a script, `link/furca-link`, that runs the emulator with the linker image:

```text
furca-emu run link.elf --fs DIR --fail-on-abort --quota …  < request
```

Command-line arguments would be more usual, but uFork has no way to pass them to a program, and inventing one would be a second new device. Messages and errors go to standard output through the I/O device. On an error the linker aborts with `#link_failed`, which `--fail-on-abort` turns into exit status 4. A Furca program cannot set the root sponsor's signal itself.

The I/O device never answers a read at the end of the input (emulator design §9.1, as uFork's reference devices), so the linker cannot see where its standard input ends. The request therefore ends with the line `end`, which `link/furca-link` appends. The alternatives were to have `furca-emu` answer a read at the end of the input, which departs from `io_dev.md` and would leave the linker waiting on other uFork machines, or to read the request from a file through the file-system device, which needs a fixed name in the `--fs` directory.

### Bytes as a balanced tree of 32-bit chunks

A file read from a blob is turned once into `Bytes`, a perfectly balanced binary tree whose leaves are fixnums of 4 bytes each. Reading a byte, half-word, word or 64-bit word at any offset takes O(log n). Each pair costs a quad of RAM, so a tree stores about 4 bytes in 32 bytes of RAM. The linker's inputs, a few hundred kilobytes at most, fit easily in the default `--ram-max` of 128 MiB.

Alternatives:
- A list of bytes: O(n) access, far too slow for section and symbol tables.
- Keeping blobs and asking the blob device per access: every read would be an `await`, so no algorithm could be a pure function.

Output is built as a list of 32-bit chunks in order, then written once into a new blob and through the file-system device.

### 64-bit words as two 32-bit halves

A 64-bit word does not fit a 63-bit fixnum: a fixnum's encoding sets bit 63. The linker keeps every word as `Word64(hi, lo)` with two 32-bit fixnums, and computes values (ROM pointers below 2^60, tag fixnums, addends) as fixnums before it splits them. An addend outside −2^62 … 2^62 − 1 is reported as out of range; no real object has one. 16-bit and 32-bit words fit a fixnum directly.

### Ordered maps for symbols

Symbol tables, the module map and the section map are AVL trees keyed by strings, in a module `furca.link.map`, generic in the value type. uFork's dicts are linked lists with O(n) lookup, which would make resolving symbols quadratic. String comparison is a function over code-point lists, since `==` compares pairs by identity.

### SHA-256 in Furca

The build id is SHA-256 over 32-bit words, with sums masked by `& 16#FFFF_FFFF` and rotations built from shifts. Fixnums of 63 bits hold every intermediate value. Golden tests check it against the standard test vectors and against the digests that the Swift compiler computes for module notes.

### Module layout

Sources live in `link/furca/link/*.furca`, so the module names follow the compiler's default `furca.link.<name>`:
- `text`, `map`, `array`, `bytes`, `result`, `sha256`: utilities;
- `elf`, `objects`: reading;
- `request`, `collect`, `symbols`, `tags`, `gc`, `layout`, `reloc`, `check`: the steps;
- `library`: reading shared objects that a request links against;
- `dynamic`: the layout and relocation of a shared object;
- `image`, `shared`, `mapfile`: writing;
- `linker`: the pipeline from a parsed request and the loaded objects to the outputs, without devices;
- `io` and `main`: the edges, `main` being the root with `boot`.

The build script compiles them in dependency order with `-I`.

### Stage 0 in Swift, and the fixed point

A target `FurcaLink` in the compiler package, on `UForkELF` and `Crypto`, implements the same request format and base §6–§7 for static 64-bit images. `furca link` exposes it. It is small, because it skips shared objects and other word formats, and it serves as an oracle: on every static 64-bit test input both linkers must give the same bytes.

`link/bootstrap.sh` builds the bootstrap chain:
1. Compile the linker's modules for `os`.
2. Link stage 1 with `furca link`.
3. Run stage 1 in `furca-emu` to link its own objects into stage 2.
4. Compare stage 1 with stage 2 byte for byte.

Alternatives:
- Linking at load time in `furca-emu`: that would put a second linker in C++.
- A checked-in seed image: a binary in the repository that nobody can review.

### Device keys from a Furca module, not from dev.asm

The examples of the specifications import the device keys from the src string `https://ufork.org/lib/dev.asm` (base §10.1, grammar §8.3). An object for such a module comes from converting uFork IR (base §5.8), which this change leaves out, so no linker could collect it. Instead, a Furca module `ufork.dev`, in `link/ufork/dev.furca`, exports the keys of `dev.asm` as constants, such as `export const debug_key = 0`. The programs that the tests link and run are copies of the examples in `link/tests/`, with the same module names, that import the keys from `ufork.dev`; the fixtures of the compiler stay copies of the specifications. A constant that is a fixnum is an absolute symbol (base §5.2), so the module is dropped from every image (base §6 step 5), and the ROM, the build id and the symbols of the hello image are those of base §10.4.

Both linkers report an import by src string as an error that names the module. Converting IR, and with it importing `dev.asm` itself, is left to the build tool.

Alternatives:
- A directive `define SYMBOL VALUE` in the request, giving imports of src strings their values: smaller, but it adds a second way to define symbols that base §6 does not have.
- Mapping src strings to paths and writing a constants-only object for `dev.asm` with a separate tool: closer to base §6, but it adds an object writer outside the compiler and a copy of `dev.asm`'s table.

### `await` copies the stack into the continuation actor

The examples that the tests run, and the linker's own device code, wait for replies with `await` (grammar §4.7), which the compiler did not support. The compiler now lowers an `await` to `actor create` of a continuation actor `k` whose state is a copy of the whole stack at the `await` and whose code is the next instruction of the handler. The continuation restores the stack with `state 0` and `part`, pushes the reply, checks its type, and goes on. So the instructions after an `await` run in `k`, and where the paths of a handler join, such as after an `if` that awaits in one branch only or at the head of a loop that awaits, the same instructions serve both actors. This works because the stack has the same layout in both and a handler that awaits keeps `self` and copies of its fields on the stack instead of reading them from the actor's state. Fields that the handler assigned before the `await` are stored with `become` at the `await`; the `become` runs only when `actor self` is the slot that holds `self`, so a continuation never takes the behavior of its actor.

Not yet: actors that serve requestor or service requests (`Requestor` and `Service` conformances, which hold sends back and hand out cancel actors) stay outside the core subset. A requestor is awaited with `to_cancel` set to `undef`.

The alternative was a CPS transformation of the syntax tree: one behavior per remainder of the handler, with only the live locals in its state. Smaller states, but every statement form that can contain an `await` needs its own split, and loops need their remainders as recursive behaviors.

Compiling the examples also showed that `alu div` leaves the remainder under the quotient (vm.md: `n d -> r q`) while the compiler expected one result; `/` and `%` now drop the half they do not need.

### The emulator collects garbage inside long transactions

SHA-256 over a megabyte runs in one transaction: a handler that calls functions for a long time. `furca-emu` collected garbage only between transactions (emulator P3), so the transaction filled RAM with stack pairs and lists it no longer used, and failed with `E_NO_MEM`. The run loop now also checks every 256 instructions, between two instructions, where nothing is half done. There the running continuation, with its stack and event, is in the continuation queue, which is a root, so the collector sees everything the transaction still needs. Collection still never happens inside an instruction, which grows RAM instead. The check costs a modulo and a comparison per instruction; collections themselves stay rare, because after one the next waits until RAM has grown by an eighth, unless RAM nears its maximum.

The alternatives were to raise `--ram-max` for each test that needs it, which only moves the limit, or to split long computations across messages, which pushes a limit of the emulator into every Furca program.

Even with the collector, the million-`a` vector of FIPS 180-4 takes about two minutes in the release build, a quarter of it in the collector. `link/run-tests.sh --slow` runs it, from `tests/slow.txt`; the regular run uses a 1000-byte vector instead, which still reads sixteen blocks across chunk boundaries.

### Reading objects needs no bulk read (checkpoint, group 14)

Measured on 2026-12-22 with the release `furca-emu` on an Apple silicon Mac, in deterministic mode, where the clock counts one microsecond per instruction: reading the eight objects of the linker so far, 280 712 bytes, into `Bytes` through `furca.link.io` takes 39.9 million instructions and 3.2 s. That is about 142 instructions and 11 µs per byte, one blob read and one `put_u8` each, at about 12.7 million instructions a second. The finished linker's objects, estimated at under a megabyte, would take about 11 s to read, well below the minute at which task 14.2 would add a bulk read (`source` of the blob device). So reads stay byte by byte.

SHA-256 costs far more per byte: about 108 µs (the million-`a` vector takes 108 s, a quarter of it in the collector). A build id covers only the segment, but the linker's own segment may hold a few hundred kilobytes, so linking stage 2 in the bootstrap (group 23) may spend tens of seconds on its build id. A faster digest would need a native one, from a device, which this change does not add.

### The bootstrap reaches its fixed point (checkpoint, group 23)

`link/bootstrap.sh` compiles the 22 modules, links stage 1 with `furca link`, and runs stage 1 in `furca-emu` to link the same objects into stage 2. Stage 1 and stage 2 are the same 759 192 bytes (a debug image: 23 134 quads of ROM, 1.5 MB of objects read). On an Apple-silicon Mac with the release build of `furca-emu`, stage 1 links stage 2 in 247 s: 4.32 × 10⁹ instructions, about 57 ns each, and 346 garbage collections, as `furca-emu --stats` counts them. No change to either linker was needed: the agreement tests of groups 15 to 22 had already made them write the same bytes. `bootstrap.sh --release`, from objects compiled for the profile release, reaches its fixed point as well: 740 960 bytes in 246 s.

The first run took 3 hours 5 minutes. With the default `--ram-max` of 2^22 quads the linker's live data came near the limit, and then `furca-emu` collects at every check, every 256 instructions (`gc_maybe` collects whenever the top of RAM is within a margin of the maximum and few cells are free), each collection marking the whole heap and freeing little. With `--ram-max` 2^24 the same link takes 4 minutes. `link/furca-link` therefore passes `--ram-max 16777216`. That a program near its memory limit slows down by a factor of 40 instead of failing is a property of the emulator's policy, left as it is in this change.

`furca-emu --stats` (emulator-cli delta) was added to count the instructions; a step of the run loop executes at most one instruction, so steps and instructions differ only by the steps that dispatch an event alone.

### The map format

The map is text, one line per entry under three headings, in layout order: `kept sections: address, quads, module and section, referrer`, each line `  ADDRESS QUADS MODULE SECTION from MODULE SECTION` or `... root`; `dropped sections: quads, module and section`, each quad section that is not kept, marked `(a discarded copy)` for a COMDAT copy that lost; `tag blocks: base, size, name`, marked `fixed` for a fixed block. Addresses and sizes are decimal quads. Stage 0 writes no map, but `LinkFixtureTests` builds the same text from stage 0's kept sections, so the Furca map is checked against stage 0's data.

### Shared objects without an oracle (groups 24 to 27)

Stage 0 writes no shared objects, so nothing gives their bytes for comparison. Three things check them instead. The golden program of addendum §12 is checked for 64-bit words and, from `fixtures/golden32` (the hand-built objects of base §10.2 in 32-bit words), for 32-bit words. Programs are loaded and run by `furca-emu`, whose loader was written from the addendum independently of the linker. During development, `llvm-readelf` read every file without complaint and decoded its RELR entries.

The implementation fixed these points, which the addendum leaves open or which follow from it:

- **The modules of a file** (§8.1) are those with a kept section, the listed modules of a library, and those that own a tag block that the kept sections use. A module of absolute symbols alone, such as `ufork.dev`, is copied into every file that uses it, as into images. It has no quad and no tag whose identity two copies could make differ, so the rule that a module is in the machine once does not need it. This is why §12 lists only `examples.hello`.
- **`DT_NEEDED`** lists the libraries from which the file imports, in the order of its imports (the importers in layout order, then their imports), with their `DT_SONAME`; `.furca.needed` lists the imported modules in the same order. A library that the request names but the file does not use gets no entry.
- **Tags.** Every tag relocation goes to `.rela.dyn`, against the block's symbol, including blocks fixed by `at`, whose symbol is `SHN_ABS`, so that the loader checks every block for overlaps. A program's blocks are `LOCAL`, because a program exports nothing. A library's blocks are `GLOBAL` when their module is listed and the object makes them global.
- **Atoms** are the names that begin with `#`. A reference to `#:symbol_t` is an error, because the loader makes it but exports no symbol for it.
- **Tables.** `.rela.dyn`, `.relr.dyn` and `.furca.needed`, and their dynamic tags, are left out when they would be empty, as in §12. `.hash` has a single bucket, which the gABI allows and the loader does not read. A library whose modules define nothing in a section has an empty ROM.
- **Checks.** The checks of base §6 step 8 run on the ROM as the loader places it at the base 16: the reserved quads, then the file's ROM with `.relr.dyn` applied. The words of `.rela.dyn` stay 0 (`#?`), which no check follows. Messages name quads by their address in that view. `rom` is refused for shared objects, because the loader checks their room.

### The file-system device behind the host slot

`furca-emu` gets a host device at key 11. In this change it serves one dynamic device, the file-system device. Shown its key, 103, the loader's grant logic asks the host device for a proxy and puts that proxy into the boot dictionary. Requests to a proxy of the host device reach the dynamic device that its handle names; file actors are host proxies too.

The file-system device holds a reference to the blob device, so that it can make blobs from what it reads and read the bytes of blobs it is asked to write. A program that uses the file-system device therefore needs the blob device too, and lists both.

Paths are resolved against the first `--fs` directory. The device walks the components itself with `openat` and `O_NOFOLLOW`, so `..` and symbolic links cannot leave the directory. Checking a path textually and then opening it would leave a race and miss symbolic links.

The alternative was a static device at a free key from 6 to 10. Rejected: programs written for uFork expect the file-system device under key 103.

### Tests

- **Library modules.** Test programs in `link/tests/` print results through the debug device. `link/run-tests.sh` compiles them, links them with stage 0, runs them in `furca-emu`, and compares their output with `.expected` files. Furca's own `test` declarations need a harness and a judge device (emulator P4, still open), so they wait.
- **Agreement with stage 0.** The compiler's `LinkFixtureTests` writes objects into `link/tests/fixtures`, the golden objects of base §10.2 and `hello` compiled for 32-bit and 16-bit words, with what stage 0 reads from them as `lib/elf_test.expected`; run with `FURCA_WRITE_LINK_FIXTURES=1` to rewrite them. Without it, the test fails when they are out of date. The Furca reader prints the same dump.
- **End to end.**
  - Golden images: base §10.4 for `os`.
  - Golden program: addendum §12.
  - Programs linked and run: hello, the protocol library and its user, fib.
  - Agreement of stage 0 and the Furca linker, and the fixed point.
- **Emulator side.** C++ tests for the host slot, the fs device and `--fs`, including escapes through `..` and symbolic links.

## Risks / Trade-offs

- **Compiler bugs** in code that has never run → each found bug gets a compiler test and a fix in this change. If a feature is missing, such as a construct the linker needs, the linker avoids it and the gap is recorded.
- **Running time.** Every instruction is interpreted, and reading a file costs one blob request per byte. Linking the linker may take minutes → measure early (task group 14), and give the build script quotas large enough. Faster bulk access, a blob `source` read, is follow-up work.
- **RAM.** A `Bytes` tree costs 8 times the size of its file, and all objects are held at once → fine for the sizes expected, and checked with the linker's own objects. `--ram-max` can grow.
- **Two linkers can drift apart** → agreement tests on every static 64-bit input, and the fixed point in CI.
- **Sandbox escapes** through the file-system device → component-wise `openat` with `O_NOFOLLOW`, and tests for `..`, absolute paths and symbolic links.
- **The fixed point hides a shared mistake**: stage 0 and the Furca linker could implement the same misreading of the spec → the golden image and program of the specifications check both against the documented bytes.

## Open Questions

- Whether `link/` should become a package with a manifest (`package.furca`) once the build tool exists. For now a shell script compiles it.
- Whether the I/O device's per-code-point interface is fast enough for maps of large programs. If not, the map could be written as a file through the file-system device instead.
