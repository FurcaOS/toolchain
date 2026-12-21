## Why

The compiler writes relocatable objects, and the emulator runs only linked images and shared objects, so no Furca program can run yet. Base §6 and addendum §9 specify a linker that keeps only what a program reaches from its root, but none exists. Written in Furca, the linker becomes the first real Furca program: it tests the compiler and the emulator at real size, and moves the toolchain toward hosting itself on uFork.

## What Changes

- A linker written in Furca, in `link/`, that runs in `furca-emu`. It reads a link request on standard input and reads its inputs through the file-system device. It writes:
  - static images (`ET_EXEC`, base §6–§7) for 16-, 32- and 64-bit words;
  - dynamic programs and shared libraries (`ET_DYN`, addendum §9) for 32- and 64-bit words.
- Only reachable code is kept. From the root (a program's `boot`, a library's exports), the linker keeps the sections that kept sections refer to and drops the rest. An optional map lists what was kept and what was dropped.
- A stage-0 linker in Swift, `furca link`, that links static 64-bit images only: enough to link the Furca linker the first time. The Furca linker then links itself, and the two images must be byte-identical.
- `furca-emu` gains uFork's file-system device (key 103) as a dynamic device behind the host device slot (key 11), limited to the directories of a new option `--fs DIR`.
- Furca library modules the linker needs: byte buffers over blobs, string comparison, an ordered map, SHA-256, ELF reading and writing.
- Compiler fixes that compiling and running the linker reveals.

## Capabilities

### New Capabilities

- `furca-linker`: link request, collecting and checking objects, symbols, tags, garbage collection, layout, relocation, checks, images, map, errors, reproducibility.
- `furca-shared-object-linking`: dynamic programs and libraries (addendum §9).
- `linker-bootstrap`: the stage-0 linker and the fixed point.

### Modified Capabilities

- `emulator-devices`: the file-system device.
- `emulator-cli`: the option `--fs DIR`.
- `furca-compiler-cli`: the command `furca link`.

## Non-goals

- DWARF: the compiler writes none yet, so the linker neither relocates it nor writes tombstones. Debug images carry `.symtab` only.
- Dead code inside a section, such as an unused handler of a reachable actor: garbage collection works on whole sections, one per top-level declaration (base §5.1).
- Converting uFork IR of assembly, Scheme or Humus modules (base §5.8), and the build tool that would drive the linker.
- Speed. The linker may need larger quotas than the emulator's defaults, which its scripts pass with `--quota`.

## Impact

- New: `link/`, with Furca sources, tests and a build script.
- Compiler package: `furca link`, stage-0 code beside `UForkELF`, compiler fixes.
- `emu/`: host device slot with the fs device, `--fs`, tests.
- Docs: base §6, addendum §9 and emulator design §9.2.
- CI: build the compiler, link the linker with stage 0, check the fixed point, run the linker's tests in the emulator.
