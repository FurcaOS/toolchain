## Why

The linker is written in Furca and links itself, but every Furca module is still compiled by the Swift compiler. A compiler in Furca completes the toolchain on uFork, is the largest test yet of the language and the emulator, and gives a place for the IR optimizer and the DWARF that the toolchain lacks.

## What Changes

- A Furca compiler written in Furca, in `compile/`, that runs in `furca-emu` like the linker. A wrapper, `compile/furca-compile`, accepts the command line of `furca compile`. Files are read and written through the file-system device.
- Behaviour equals the Swift compiler's, which is the oracle:
  - the same diagnostics, in the same order;
  - the same exit statuses;
  - the same IR JSON;
  - the same object bytes, apart from DWARF.
- DWARF 5 in debug objects, as base §8 specifies:
  - line table, declarations, variable locations, frames and fault entries;
  - none in release.

  With the test option `--no-dwarf`, debug objects equal the Swift compiler's.
- The Furca linker relocates DWARF into debug images and shared objects, with tombstones for dropped sections (base §6, addendum §11.3).
- `--optimize` (`-O`), only in the Furca compiler:
  - It optimizes the IR after lowering. Behaviour stays the same; only size and instructions run differ.
  - In debug builds, only passes that keep the DWARF exact run (base §9).
- A bootstrap. The Swift compiler compiles the Furca compiler, and the Furca linker links it into stage 1. Stage 1 then compiles the same sources, and the objects must equal.
- Library modules for the compiler; it reuses the linker's modules for bytes, text, maps, SHA-256 and objects.
- Fixes that the work reveals.

## Capabilities

### New Capabilities

- `furca-self-hosted-compiler`: the compiler in Furca. Covers its command line, inputs and outputs, and equality with the Swift compiler.
- `furca-dwarf-emission`: the DWARF of debug objects.
- `furca-ir-optimization`: `--optimize`, its passes and what they preserve.
- `compiler-bootstrap`: stage 0, the agreement corpus, the fixed point.

### Modified Capabilities

- `furca-linker`: debug images carry relocated DWARF.
- `furca-shared-object-linking`: debug shared objects carry DWARF (addendum §11.3).
- `ufork-garbage-collection`: near the maximum of RAM, a large live heap is no longer marked at every check.
- `elf-object-emission`: "No debug information yet" now applies to the Swift compiler only.

## Non-goals

- An optimizer or DWARF in the Swift compiler. Optimized bytes and DWARF have no oracle; other checks cover them.
- Constructs outside the core subset.
- A debugger that reads the DWARF.
- The texts of Swift's argument parser. Usage errors need only exit status 2, and the missing-target message.
- Speed. A JIT is a separate change.
- Making the Furca compiler the default.

## Impact

- New: `compile/` (sources, wrapper, tests, bootstrap, README).
- `link/`: DWARF in images and shared objects, and shared modules. Its fixed point must hold.
- `compiler/`: fixes, and fixture tests.
- `emu/`: fixes only, if needed, such as loading images with DWARF.
- CI: a workflow for the compiler's tests and bootstrap, with `llvm-dwarfdump`.
- Docs: `compile/README.md`, the optimizer in grammar §7, and base §8 notes from the implementation.
