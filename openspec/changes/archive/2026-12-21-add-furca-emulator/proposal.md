## Why

The compiler writes 64-bit uFork ELF objects, but nothing runs 64-bit uFork programs: uFork's virtual machines have 16-bit or 32-bit words. `docs/dev/emulator.md` (draft 0.2) designs `furca-emu`, the reference machine `Vm.Os`. Building it gives the object format and addendum A a first consumer, and starts the C++ code base that will grow into the JIT virtual machine on Raspberry Pi computers.

## What Changes

- Add a C++23 CMake project, `emu/`, with the libraries `ufork_word`, `ufork_elf`, `ufork_core`, `ufork_loader`, `ufork_devices` and the tool `furca-emu`, built and tested on x86-64 Linux, AArch64 Linux and macOS.
- Read and validate ELF files with 64-bit words: static images (`ET_EXEC`, base §7) and dynamic programs and shared libraries (`ET_DYN`, addendum A), including RELR decoding.
- Boot static images as base §7.4 and uFork's `boot.md` describe.
- Load dynamic programs with their libraries in operating-system mode (addendum §10.1): ROM allocation, modules and interface hashes, symbols, atoms, tag blocks and dynamic relocations.
- Interpret uFork's instructions with the semantics of `core.rs`, widened to 63-bit fixnums, with sponsors, scheduler, transactions and quotas.
- Collect garbage between transactions, and unload shared objects that nothing reaches any more (addendum §10.2).
- Provide the core devices debug, clock, timer, I/O, random and blob, and a deterministic mode with a virtual clock and seeded randomness.
- Provide the commands `run`, `os` and `info`, abort reports with symbols, and exit statuses.
- Settle the open proposals P1–P3 and P5–P10 of the emulator design as it proposes them, and bring the design to draft 1.0.

## Non-goals

- A JIT compiler. The decoded-instruction cache leaves room for one, but no native code is generated.
- 16-bit and 32-bit words.
- The host device (key 11), dynamic devices, and the file system, TCP and AWP devices.
- Test verdicts through a judge device (P4), and running uFork's assembly tests as converted images: both wait for the linker.
- DWARF, a debugger, RAM snapshots, signatures, a GUI, Windows and 32-bit ARM.

## Capabilities

### New Capabilities

- `ufork-elf-reading`: parsing and checking ELF files of the base format and addendum A, RELR, and a test-only writer.
- `static-image-loading`: checking, validating and booting a static image into ROM.
- `dynamic-program-loading`: operating-system mode: programs and libraries with modules, symbols, atoms, tags and relocations.
- `ufork-execution`: words, memory, run loop, instructions, transactions, quotas, aborts and the decoded-instruction cache.
- `ufork-garbage-collection`: the collector, RAM growth, and unloading of unreachable shared objects.
- `emulator-devices`: the device model, the core devices, device grants and deterministic mode.
- `emulator-cli`: commands, options, reports, tracing and exit statuses.

### Modified Capabilities

None: the compiler's specifications do not change.

## Impact

- New code: `emu/` (C++23 within GCC 12 and Clang 16, CMake 3.25 with presets).
- New test dependency: Catch2 v3, fetched by CMake. No run-time dependencies besides the C++ standard library and POSIX.
- CI: a workflow that builds and tests `emu/` on the three platforms.
- Documents: `docs/dev/emulator.md` goes to draft 1.0; base §4.1 gains the 64-bit RAM and capability encodings (P2).
