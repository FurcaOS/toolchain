## Why

The grammar promises a standard library `std` that comes with the build tool, but there is none. Every program writes its own list and text functions, and `link/` and `compile/` share theirs informally. uFork already has a tested assembly library with lists, dictionaries, deques, blobs, actor idioms, requestors and test helpers. Furca programs cannot use it: they can import `https://ufork.org/lib/...`, but nothing turns those modules into objects, so the linker rejects them, and the code that the compiler makes for a call of an assembly procedure is wrong.

## What Changes

- Add `std/`, a library of 22 Furca modules under the package name `std`:
  - 18 modules that give uFork's assembly modules Furca names and types, such as `std.list`, `std.deque`, `std.requestor` and `std.dev`;
  - 4 modules written in Furca: `std.text`, `std.math`, `std.result` and `std.map`. `std.list` also gets `map`, `filter`, `fold` and similar functions.
- Keep a copy of uFork's 31 assembly modules in the repository, at a fixed commit, with their license.
- Add an assembler written in Furca, `compile/furca-assemble`, that turns a uFork assembly module into an object.
- Let the linker link modules that are imported by a URL, from objects in its search directories. **BREAKING**: such an import is no longer always an error.
- Fix calls of imported procedures: an import item with a function type is called as assembly code expects.
- Let the linker check that such a name is an instruction.
- Give each function that is imported from another module a closure of its own, also when two modules use the same name.
- Let a source of the emulator's blob device answer a request at the end of the blob with no bytes, as uFork's JavaScript device does; `blob_io.asm` depends on it.
- Add `std/build.sh` and `std/run-tests.sh`, which also run the tests that uFork ships inside its assembly modules, and run them in the CI.

## Capabilities

### New Capabilities

- `standard-library`: the modules of `std`, how they relate to uFork's assembly library, how they are built, and how they are tested.
- `ufork-assembler`: the command that assembles uFork assembly into objects.

### Modified Capabilities

- `ufork-ir-generation`: calls of procedures from other languages.
- `furca-linker`: collecting modules that are imported by URL, and checking the types of imported procedures.
- `emulator-devices`: a source of the blob device at the end of the blob.

## Non-goals

- Event drivers such as a ticker, and requestors or services written in Furca: the compiler does not support events and these conformances yet.
- `std.build`, the types of package manifests; it belongs to the build tool.
- Fetching modules from the network.
- Wrappers for `hum.asm`, `scm.asm`, `div_mod.asm` and `timer.asm`. They can still be imported by URL.
- Assembling Scheme or Humus, and debug information for assembly modules.
- Moving `link/` and `compile/` to `std`; the bootstrap stays independent of it.

## Impact

- New: `std/`, and the assembler in `compile/`.
- `compile/`: lowering of calls, two operations of the IR, closures of imported functions. `link/`: the collector and the checks. Both images change, so both bootstraps must run.
- `emu/`: the blob device.
- `docs/dev/grammar.md` §4.1, `docs/dev/object-format.md` §5.8, and `.github/workflows/compiler.yml`.
- License: the copied modules are under the Apache License 2.0.
