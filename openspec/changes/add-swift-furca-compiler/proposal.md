## Why

Furca has a grammar and an object format (both draft 1.1) but no compiler, so no Furca program can run and neither specification has met an implementation. The compiler is the first piece of the toolchain: the linker, the emulator and the debugger all depend on its objects.

## What Changes

- Add a dedicated Swift package, `compiler/`, to the repository: libraries for each compiler stage and a `furca` command-line tool.
- Parse Furca source text into an abstract syntax tree, following the full lexical and syntactic grammar of `docs/dev/grammar.md` (draft 1.1). This includes semicolon insertion, disambiguation, and diagnostics with positions in code points.
- Check names and types for a core subset of the language: modules, imports, constants, functions, records, enums, protocols without events, actors with pattern and selector handlers, `send`, `create`, `become`, `boot` and `test`. Other constructs parse but are rejected with a diagnostic.
- Lower the checked tree to an in-memory uFork IR, and write it as uFork IR JSON (uFork `docs/ir.md`), with `debug` ranges, so that uFork's own tools can load the output.
- Write ELF relocatable objects (`.o`) as `docs/dev/object-format.md` §5 defines them: sections per declaration, relocations, symbols, tag blocks, atoms in COMDAT groups, the module note, imports and the interface. The writer covers all three word formats (16-bit, 32-bit, 64-bit), chosen by the target.
- Read the interfaces of imported Furca modules from their objects, so that a module compiles without the sources of the modules that it imports.

## Non-goals

Each of these is left for a later change:

- DWARF debug information.
- Event handlers and `emit`, mixins, projections, and `await` with requestors and services.
- The linker, images and shared objects.
- Converting IR of other uFork languages into objects (object format §5.8).

## Capabilities

### New Capabilities
- `furca-parsing`: lexing and parsing of Furca source into a syntax tree with source positions, and syntax diagnostics.
- `furca-semantic-analysis`: name resolution, the rules outside the grammar (grammar §6) and type checking, for the core subset.
- `ufork-ir-generation`: lowering of checked modules to uFork IR, and writing it as uFork IR JSON.
- `elf-object-emission`: writing Furca objects in the ELF format of the object format specification, §3 to §5.
- `furca-compiler-cli`: the `furca` command: inputs, options for target and profile, output files, import search, diagnostics and exit status.

### Modified Capabilities

None: the project has no specifications in `openspec/specs/` yet.

## Impact

- New code: `compiler/` (Swift package, Swift 6 language mode), built and tested on macOS and Linux.
- New dependencies: `swift-argument-parser` for the command line, and `swift-crypto` for SHA-256 on Linux, where CryptoKit is not available.
- The documents `docs/dev/grammar.md` and `docs/dev/object-format.md` become the reference for the tests. Where the implementation finds a gap or contradiction in them, the documents are corrected in the same change.
- The objects written here are the input of the planned linker and, through it, of the emulator described in `docs/dev/emulator.md`.
