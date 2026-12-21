## Context

The repository has the Furca grammar (draft 1.2), the object format (draft 1.2) with addendum A for shared objects (draft 0.3), a Swift compiler that writes objects, and the emulator design `docs/dev/emulator.md` (draft 0.2, "the design" below). The design was written against base draft 1.1; draft 1.2 added the qualifier numbers of the qualified op-codes (base §4.1), which the interpreter needs. There is no linker yet, so no tool writes images or shared objects: the emulator's tests must write them themselves.

The design is detailed. This document records how the change implements it, the open proposals it settles, and the points where the change has to decide something the design leaves open or gets wrong.

Constraints:

- uFork's semantics come from `vm.md` and `core.rs` at commit `9401339`; `core.rs` decides where they differ (design §2).
- The code must build with GCC 12 and Clang 16, the compilers of current Raspberry Pi OS and Debian, on AArch64 and x86-64 Linux and on macOS.
- Files are untrusted input; the loader runs before anything is validated.
- The code base is meant to become the JIT virtual machine; nothing here may block that path.

## Goals / Non-Goals

**Goals:**

- Phases 1 to 4 of design §12, and from phase 5 the fuzzing and the decoded-instruction cache.
- The golden examples of base §10.4 and addendum §12 run, and their bytes and values are pinned by tests.
- Reproducible runs in deterministic mode.
- The design brought to draft 1.0, with its proposals decided and its gaps fixed.

**Non-Goals:**

- The JIT compiler; the host device (key 11) and dynamic devices; the file system, TCP and AWP devices.
- The judge device of P4 and conformance through converted uFork test images, which need the linker. Conformance in this change means porting the cases of uFork's Rust tests (`cargo test --lib` in `vm/rs`) to C++ unit tests.
- 16-bit and 32-bit words, DWARF, RAM snapshots.

## Decisions

### Settle P1–P3 and P5–P10 as the design proposes them

| # | Decision |
|---|---|
| P1 | Grant only the devices of `NT_FURCA_DEVICES`; `--grant-all` for other toolchains |
| P2 | RAM pointers `0x4…` and capabilities `0x6…` with 60-bit offsets; added to base §4.1 |
| P3 | Collect only between transactions; grow RAM inside an instruction |
| P5 | The six CMake targets of design §3.2 in `emu/` |
| P6 | The defaults of design §10.2 |
| P7 | Static images only for machine 3, `Os` |
| P8 | C++23 within GCC 12 and Clang 16 |
| P9 | No run-time dependencies; Catch2 v3 for tests; own ELF reader and option parser |
| P10 | Machine errors as values, load errors as `std::expected`, no exceptions for control flow |

*Alternative:* leave them open until implementation. Rejected: each shapes the code from the first task (P5, P8, P9, P10) or a test that pins behaviour (P1, P2, P3, P6, P7), and none has a competing proposal. P4 stays open, because its harness belongs to the linker's change.

### Library layout

As design §3.2: `ufork_word` (header only) ← `ufork_core` ← `ufork_loader` → `ufork_elf`; `ufork_devices` → `ufork_core`; `furca-emu` on top. `ufork_core` never includes an ELF header: the loader writes quads through a narrow interface (`Machine::rom_write_range`, `rom_seal`, `create_bootstrap`), so that the operating system can later load from other sources.

*Alternative:* one library. Rejected: the linker and debugger will reuse `ufork_elf` without the machine, and the JIT must depend on `ufork_core` without the loader.

### Untrusted input through one cursor

All reads of a file go through a `ByteReader` over `std::span<const std::byte>` with checked `u16`/`u32`/`u64` reads, and every range is checked with overflow-safe arithmetic (`offset <= size && length <= size - offset`). Parsing returns `std::expected<T, LoadError>`, where `LoadError` holds a kind, a message and an optional file offset. The fuzz target calls the same entry points as the tool.

*Alternative:* `mmap` and struct overlays. Rejected: casts between bytes and structs break ES.48 and alignment on some hosts, and give no single place to check bounds.

### Machine state as plain data

`Machine` holds ROM and RAM as `std::vector<Quad>`, the reserved RAM at its `vm.md` offsets, and a `RunState` struct (continuation, stack top, current sponsor, quotas) with a fixed layout that native code can later address. The interpreter is one function with a `switch` on the decoded op-code; devices are the only virtual calls. Reserved RAM, the queues and the sponsor quads keep the shapes of `core.rs`, so that its algorithms port function by function and its tests port case by case.

*Alternative:* a fresh object model with C++ classes per actor and event. Rejected: it would change the semantics in subtle ways and make the Rust tests hard to port.

### Arithmetic helpers in `ufork_word`

Fixnum operations are `constexpr` free functions on `std::uint64_t` that sign-extend from bit 62 (`(x << 1) >> 1` on a signed copy, done with `std::bit_cast`). Shifts and rotations compute their result directly and are tested against a port of `core.rs`'s per-bit `bitsr` for counts 0 to 130. Euclidean division handles −2^62 ÷ −1, whose quotient wraps to −2^62.

### Loader with a transaction log

`load_program` records every allocation of the call (ROM extents, atoms, tag blocks, symbol, module and build-id entries) in an undo log, and replays the log backwards on failure. ROM extents are allocated first fit from quad 16. For the golden test of addendum §12, `LoaderOptions` lets a test pin the next base and pre-create atoms at chosen addresses; the tool never sets these.

*Alternative:* check everything before allocating anything. Rejected: atoms and tags of a library depend on what earlier libraries of the same call created, so checks cannot all come first.

### Collector with load-map marking

The collector marks from the roots of `vm.md` and, for each ROM pointer it meets in a field, looks the pointer up in the load map (a vector of ranges sorted by base, binary search) and sets that file's mark bit. Unloading runs after the sweep, repeatedly, so that a library freed by unloading its last dependant goes in the same pass. Freed ROM extents clear their entries of the decoded-instruction cache.

### Devices and host work

`Device` is the abstract class of design §9.1. Host work is collected through `pending()` and a queue that the run loop drains, so the machine stays single-threaded. A `HostClock` interface has a real implementation (`clock_gettime(CLOCK_MONOTONIC)`) and a virtual one for deterministic mode; the timer and the run loop's idle wait use it. In deterministic mode the clock advances 1 µs per executed instruction, and the I/O device reads standard input completely before the run, because input timing would otherwise change the interleaving. `io_dev.md` does not say what a read gets at the end of the input, and the reference devices never answer it; the emulator does the same, but then stops waiting for standard input, so that the run loop can become idle. While a read waits for input, the device asks to be polled every millisecond.

### Command line

A small hand-written option parser (P9). Exit statuses as design §10.3, plus 64 (`EX_USAGE` of `sysexits.h`) for usage errors, which the design leaves undefined. The debug device prints values in the notation of uFork's assembler (`+42`, `#hello`, `#nil`, lists in parentheses), one message per line.

### Tests

Catch2 v3 through `FetchContent`, one test executable per library, registered with `ctest`. A `QuadBuilder` writes ROM for instruction, scheduler, sponsor and collector tests. Golden files are written by the `ufork_elf` test writer, not checked in as binaries, so their bytes are reviewed as code. CI runs the `dev` preset (sanitizers) on x86-64 Linux, AArch64 Linux (GitHub's `ubuntu-24.04-arm` runner, or `qemu-user` where that is unavailable) and macOS, plus `clang-tidy` and a format check.

## Risks / Trade-offs

- [The design's operand decoding] Design §7.2 says the qualified group takes "the bottom 4 bits of Y, unsigned", but base §4.1 (draft 1.2) gives `end abort` the qualifier −1. → Decode as `core.rs` does, checked in the first instruction task; correct design §7.2 in the documentation task.
- [Stack order of `alu div`] `core.rs` and `ufork.js` reserve `div` without implementing it, and `vm.md` gives two orders (`q r` in its summary table, `r q` in its `alu` section). The Furca compiler lowers `/` to one `alu div` and `%` to `a - (a / b) * b`, so it expects one result. → The emulator pushes `r q` (quotient on top, like Forth's `/MOD`), as the `alu` section says; the compiler must drop the remainder after `/` and use it for `%`, a follow-up outside this change.
- [`E_NO_MEM` during an instruction] `core.rs` only audits it; the ufork-garbage-collection spec requires `run_loop` to return it for the root sponsor. → The emulator treats it like the quota errors: the transaction is retried later and the error goes into the sponsor's signal.
- [Collecting a large live heap after every transaction] With the trigger "free quads below 1/8 of RAM", a heap that is all live would be marked after every transaction. → After a collection, the next waits until the top of RAM has grown by another eighth; `gc_free_divisor` 0 switches the trigger off (tests that hold actors only from the host use it).
- [Scope contradiction] Design §1 puts the host device out of scope while §12 lists it in phase 5. → Out of scope here; the documentation task moves it to a later phase.
- [How `run_loop` reports its limit] `run_loop.md` may signal an exhausted limit the same way as idleness. → `Machine` records why the loop stopped, which the CLI reads for exit status 3; the signature `Signal run_loop(limit)` stays.
- [RAM growth invalidates references] Growing `std::vector<Quad>` moves RAM. → The interpreter holds RAM offsets, never references or iterators, across an allocation; a sanitizer build with a tiny `--ram-init` exercises growth on every allocation.
- [Semantic drift from `core.rs`] A port by hand can differ in corner cases. → Port the Rust unit tests; fuzz the interpreter; run both examples on every CI platform.
- [No linker] The golden files come from the emulator's own writer, so a shared misreading of the format would pass. → The writer reproduces the byte offsets and values printed in base §10.4 and addendum §12, which the compiler's tests also pin; real linked files replace them when the linker exists.
- [AArch64 CI] GitHub's ARM runners may not be available to the repository. → Fall back to cross-compiling with the `aarch64-cross` preset and running tests under `qemu-user`; a Raspberry Pi run is a manual check of phase 1.

## Migration Plan

New code only; nothing to migrate. The documents change in the same change: `docs/dev/emulator.md` to draft 1.0 with the decisions above, and base §4.1 with the RAM and capability encodings of P2.

## Open Questions

- P4, test verdicts through a judge device, waits for the linker's change.
- ~~Whether the qualifier and index operands are full fixnums or bit fields in `core.rs`~~ Answered from `core.rs` at commit `9401339`: both are whole fixnums. A qualified op-code compares Y with the qualifier fixnum (`end abort` is the fixnum −1). An index operand (`pair`, `part`, `nth`, `pick`, `roll`, `dup`, `drop`, `msg`, `state`) is a fixnum from −32 to 31; outside that range, and for an unknown op-code or qualifier, the instruction fails with `E_BOUNDS`, not `E_NOT_EXE`. `E_NOT_EXE` is for continuing at a quad that is not an instruction. Errors other than `E_MEM_LIM`, `E_CPU_LIM`, `E_MSG_LIM`, `E_STOP` and `E_NO_MEM` do not set the sponsor's signal: `core.rs` aborts the transaction, consumes the event and reports the error to the audit function. The emulator follows `core.rs`; the ufork-execution spec says so.
