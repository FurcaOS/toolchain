## Context

The repository holds three specifications and no code: the Furca grammar (`docs/dev/grammar.md`, draft 1.1), the object format (`docs/dev/object-format.md`, draft 1.1, with addendum A for shared objects) and the emulator design (`docs/dev/emulator.md`). This change adds the compiler: source text in, uFork IR and ELF relocatable objects out. The compiler is a dedicated Swift package in `compiler/`.

Constraints that shape the design:

- Source positions count Unicode code points (uFork `docs/ir.md`, object format §3.4), whereas Swift's `String` indexes by grapheme cluster.
- uFork IR (JSON) has no place for tag blocks or program-wide atoms (object format §1), but the objects need both.
- The objects must be reproducible byte for byte (object format §9).
- An importing module compiles from the interface in an object, without the imported source (object format §5.7).
- The compiler must run on macOS, where the author works, and on Linux, where CI and the Raspberry Pi run.

## Goals / Non-Goals

**Goals:**

- A complete front end for grammar 1.1: every construct parses, with positions and good diagnostics.
- Semantic analysis and code generation for the core subset that the `furca-semantic-analysis` spec lists, end to end to objects that the planned linker can take.
- Libraries split by stage, so that the linker and the debugger reuse the ELF and IR code.
- Deterministic output, and tests that pin the examples of the specifications.

**Non-Goals:**

- DWARF debug information (object format §8).
- Event handlers and `emit`, mixins, projections, `await` with requestors and services, `Requestor` and `Service` conformances: they parse, and semantic analysis rejects them as not supported yet.
- The linker, images, shared objects and the build tool with `package.furca`.
- Converting IR of uFork assembly, Scheme or Humus into objects (object format §5.8).
- Optimizations beyond what the debug profile allows (object format §9).

## Decisions

### Package layout

`compiler/Package.swift` (Swift tools version 6.0, Swift 6 language mode) with these targets:

| Target | Kind | Content |
|---|---|---|
| `FurcaSyntax` | library | source text, lexer, parser, syntax tree, diagnostics |
| `FurcaSema` | library | scopes, declarations, types, name resolution, rule checks, type checker |
| `FurcaIR` | library | the uFork IR model with symbolic extensions, lowering, the IR JSON writer |
| `UForkELF` | library | a generic ELF writer for both classes and byte orders, and the uFork layer: words, relocations, tag blocks, atoms, notes, Furca sections |
| `FurcaDriver` | library | the pipeline, import search, reading and writing interfaces |
| `furca` | executable | the command line, on `swift-argument-parser` |

*Alternative:* one module. Rejected: separate targets keep the dependencies one-directional (`FurcaSyntax` ← `FurcaSema` ← `FurcaIR` ← `FurcaDriver`, with `UForkELF` independent of the front end), allow faster tests, and let the linker depend on `UForkELF` alone.

### Source text as an array of Unicode scalars

The lexer works on `[Unicode.Scalar]`, decoded once from UTF-8 with strict validation, and positions are indices into it, so a position *is* the code-point offset that the IR and the object format need. A line table maps offsets to lines and columns for diagnostics.

*Alternative:* `String` with `String.Index`. Rejected: its indices count grapheme clusters, and converting to code points at every node is error-prone and slow.

### Hand-written lexer and recursive-descent parser

The lexer produces tokens with a "preceded by a line break" flag. Semicolon insertion (grammar §3.3) runs as a filter between lexer and parser, which needs one token of look-ahead past the line break. The parser is recursive descent, with Pratt parsing for the operator precedences of grammar §4.8. It splits `>>` and `>>>` inside type arguments (grammar §3.6). On an error, it synchronizes at the next `;` or `}` at the nesting level of the statement or declaration.

*Alternative:* a parser generator. Rejected: Swift has no mature one, and both semicolon insertion and the splitting of `>>` need hand-written control anyway.

### Syntax tree and side tables

The syntax tree uses value types (`struct`s and `indirect enum`s, all `Sendable`), and every node carries a `NodeID` and a source range. Semantic analysis does not change the tree: resolved declarations, types and constant values go into side tables keyed by `NodeID`.

*Alternative:* a class hierarchy with mutable fields. Rejected: side tables keep the tree immutable and thread-safe under Swift 6 concurrency checking, and let later stages, such as DWARF, add their own tables.

### Type checking

Types are an `indirect enum` (`FType`) of built-in types, nominal types that refer to declarations, tuples, lists, dicts, optionals, function types and type parameters. The checker is bidirectional: it checks an expression against an expected type where one is known and infers it otherwise, as grammar §4.10 assumes for lambda parameters and return types. Generic functions are checked once against the bounds of their type parameters, and their calls by substitution. Subtyping is nominal, through declared conformances (grammar §6 rule 21).

### Interfaces from the parser

The interface text (object format §5.7) is written by a canonical printer that prints exported declarations from the syntax tree in one fixed layout, without comments, so that formatting and private changes do not alter the hash. To read an interface, the compiler parses its text with the same parser in a mode where bodies may be left out, and enters the declarations into semantic analysis as an imported module.

*Alternative:* a binary format for interfaces. Rejected by object format §5.7, which defines the interface as Furca text, and a second reader would have to be kept in step with the parser.

### IR with symbolic extensions

`FurcaIR` models uFork IR (definitions, refs, literals, fixnums, types, pairs, dicts, quads, instructions with `k`, or `t` and `f`, and debug ranges) and adds three kinds of value that uFork IR cannot express: a tag reference (block, position), an atom reference (name), and a site reference (the instruction that pushes an abort reason). The code generator emits instructions while it tracks the depth of the stack at each instruction, which the stack operations need now and the DWARF frame information (object format §8.6) later.

The two writers resolve the extensions differently:

| Extension | IR JSON | ELF object |
|---|---|---|
| tag reference | the base placed for the module alone plus the position | `R_UFORK_TAG*` against the block symbol |
| atom reference | a private definition of the atom quad | `R_UFORK_VALUE*` against the atom's symbol in its COMDAT group |
| site reference | a ref to the instruction's definition | `R_UFORK_VALUE*` against the section symbol plus the offset |

### Assigning quads to sections

Each top-level declaration owns the instructions and data reachable from it that no other declaration owns: instructions go to `.text.<name>` and other quads to `.rodata.<name>` (object format §5.1). A quad shared by two declarations, such as a constant list that two functions use, stays in the section of the first in source order, and the second refers to it through that section's symbol. The order of quads in a section follows the order of execution where it can, so that a `k` field mostly names the next quad.

### Deterministic writers

Both writers produce bytes in a fixed order: the IR JSON writer is hand-written with a fixed key order (`kind` first, then the fields in the order of uFork `docs/ir.md`) and no dependence on dictionary iteration; the ELF writer orders sections by declaration order and symbols by the rule of object format §5.2. Paths that enter files are package-relative.

*Alternative:* `JSONEncoder` with `.sortedKeys`. Rejected: alphabetical keys make the IR hard to read, and the encoder's number and escape formatting is not specified.

### Dependencies

`swift-argument-parser` for the command line, and `swift-crypto` for SHA-256, which on Apple platforms forwards to CryptoKit and on Linux brings its own implementation. Tests use Swift Testing.

## Risks / Trade-offs

- [The grammar is large, and the specifications have never met an implementation] → The parser is built and tested against all examples of grammar §8 first. Contradictions found there are fixed in `docs/dev/grammar.md` in the same change, with a note in its decisions table.
- [The core subset may not be enough for useful programs] → The subset covers the examples of object format §10 and grammar §8.2 to §8.6; the excluded features come as separate changes, each with its own spec.
- [IR JSON with module-local tags is wrong for programs whose modules share protocols without `at`] → The JSON is documented as an inspection and interoperability format, and says so in its `"furca"` property; objects are the real output.
- [Pinning object format §10.2 byte for byte ties the compiler to one instruction selection] → The golden test checks the example as written. If a better selection is found, the example in the specification is updated together with the test.
- [Swift on Linux lacks some Foundation behaviour] → The compiler uses Foundation only for file I/O and runs the test suite on Linux in CI from the first task.

## Migration Plan

None: the change adds a new package and touches no existing code. The specifications are only edited where implementation reveals an error.

## Open Questions

- How is the module name derived when `--module` is not given: from the path relative to a package root, or from a `package.furca` that the build tool reads later? Until the build tool exists, the compile command requires `--module` for modules outside a directory that names them.
- The predefined names of grammar §4.10 (`Any`, `Bool`, `Fixnum`, `Char`, `String`, `Symbol`, `Pair`, `List`, `Dict`, `Actor`, `Behavior`, `Requestor`, `Service`, `Sponsor`, `Type`, `Undef`) are built into `FurcaSema`. The grammar uses protocols such as `Ord` and `Hash` in examples but defines none; which protocols a prelude or `std` provides, and how operators such as `<` relate to them, is left to a later change, and this one supports `<` only on `Fixnum`.
- Whether the 16-bit word format is tested on the FPGA early, or only through `readelf` and the planned linker.
