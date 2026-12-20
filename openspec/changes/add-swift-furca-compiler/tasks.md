## 1. Package skeleton

- [x] 1.1 Create `compiler/Package.swift` (tools version 6.0, Swift 6 language mode) with the targets `FurcaSyntax`, `FurcaSema`, `FurcaIR`, `UForkELF`, `FurcaDriver` and `furca`, one placeholder source file each, and a test target per library
- [x] 1.2 Add `swift-argument-parser` and `swift-crypto`, pinned in `Package.resolved`
- [x] 1.3 Verify that `swift build` and `swift test` succeed

## 2. CI and fixtures

- [x] 2.1 Add a CI workflow that runs `swift build` and `swift test` on macOS and Linux
- [x] 2.2 Add `compiler/Tests/Fixtures/` with the examples of grammar §8.1 to §8.8 and object format §10.1 as `.furca` files
- [x] 2.3 Add a test helper that loads a fixture by name, and a test that loads all of them

## 3. Source text

- [x] 3.1 Implement `SourceFile` with strict UTF-8 decoding into `[Unicode.Scalar]`, reporting the byte offset of invalid sequences
- [x] 3.2 Reject control characters and the bidirectional characters of grammar §3.1
- [x] 3.3 Implement the line table from code-point offsets to lines and columns
- [x] 3.4 Test invalid UTF-8, U+202E in a comment, and columns after multi-byte code points

## 4. Diagnostics

- [x] 4.1 Implement `Diagnostic` (severity, message, source range) and a collecting `DiagnosticEngine`
- [x] 4.2 Implement the renderer `file:line:column: error: message` with the source line and a caret
- [x] 4.3 Test the rendering, including a caret after multi-byte code points

## 5. Lexer: names and punctuation

- [x] 5.1 Define `Token` with kind, range and a "follows a line break" flag
- [x] 5.2 Lex identifiers (`LowerId`, `UpperId`), keywords, `_` and quoted identifiers
- [x] 5.3 Lex operators and punctuators by longest match, line comments and nested block comments
- [x] 5.4 Test the nested-comment scenario and longest match for `>>>=`

## 6. Lexer: literals

- [x] 6.1 Lex decimal and radix integer literals, checking radix range, digits, `_` placement and leading zeros
- [x] 6.2 Lex character and string literals with all escapes, and reject line breaks inside them
- [x] 6.3 Lex symbol literals, and reject `#t`, `#f`, `#nil` and `#?` with a hint to `true`, `false`, `nil` and `undef`
- [x] 6.4 Test the literal scenarios of the `furca-parsing` spec

## 7. Semicolon insertion

- [x] 7.1 Implement the filter with the ending and continuing tokens of grammar §3.3, looking past blank and comment-only lines, and at the end of input
- [x] 7.2 Test the three semicolon scenarios of the `furca-parsing` spec and the `} else {` layout

## 8. Syntax tree

- [ ] 8.1 Define `NodeID`, `SourceRange` and the node types for modules, declarations and types
- [ ] 8.2 Define the node types for statements, expressions and patterns, as `Sendable` value types
- [ ] 8.3 Implement a tree dumper for golden tests, and test it on a hand-built tree

## 9. Parser: modules and simple declarations

- [ ] 9.1 Implement the parser core: token cursor, `expect`, diagnostics, `NodeID` allocation
- [ ] 9.2 Parse modules, imports with typed items, exports, `const` and `type` declarations
- [ ] 9.3 Test with golden dumps

## 10. Parser: types and patterns

- [ ] 10.1 Parse types (grammar §4.10), splitting `>>` and `>>>` inside type arguments
- [ ] 10.2 Parse patterns (grammar §4.9): bindings, literals, tuples, lists, records, `is`, `$x`, or-patterns
- [ ] 10.3 Test the nested-type-arguments scenario and each pattern form

## 11. Parser: operator expressions

- [ ] 11.1 Parse primary expressions: literals, names, grouping and tuples, lists and dicts
- [ ] 11.2 Parse binary and unary operators with a Pratt parser for the precedences of grammar §4.8, rejecting chained comparisons
- [ ] 11.3 Test precedences, the grouping-and-tuples scenario and the chained-comparison scenario

## 12. Parser: postfix and compound expressions

- [ ] 12.1 Parse calls with named arguments, member access, indexing and `|>`
- [ ] 12.2 Parse lambdas (extending to the right), `create`, and `if` and `match` expressions
- [ ] 12.3 Test with golden dumps, including grammar §5 rules 7 and 8

## 13. Parser: functions, records and enums

- [ ] 13.1 Parse functions with type parameters and bounds, parameters with defaults, return types and `=` bodies
- [ ] 13.2 Parse records and enums with fields, methods and conformances
- [ ] 13.3 Test with golden dumps

## 14. Parser: protocols

- [ ] 14.1 Parse protocols with `at`, handler, method and event members, and default bodies
- [ ] 14.2 Parse projections `protocol P = Q { a, b }`
- [ ] 14.3 Test with golden dumps

## 15. Parser: actors and mixins

- [ ] 15.1 Parse actors and mixins with state parameters, conformances, `with` clauses and `let` and `var` fields
- [ ] 15.2 Parse pattern, selector and event handlers with guards (grammar §5 rule 4)
- [ ] 15.3 Test with golden dumps

## 16. Parser: statements and entry points

- [ ] 16.1 Parse `let`, `var`, assignments, `return`, `break`, `continue`, `while` and `for`
- [ ] 16.2 Parse `send … to … via`, `emit`, `become`, `abort`, `assert` and `await … else`
- [ ] 16.3 Parse `boot` and `test`
- [ ] 16.4 Test with golden dumps, including grammar §5 rule 10

## 17. Parser: recovery and conformance

- [ ] 17.1 Implement recovery at the next `;` or `}` of the enclosing statement or declaration
- [ ] 17.2 Test the two-independent-errors scenario
- [ ] 17.3 Test that every fixture of grammar §8 parses without diagnostics, and fix the parser or, with a note, the grammar

## 18. Semantic analysis: names

- [ ] 18.1 Implement scopes and declaration tables, and resolve names to declarations in side tables keyed by `NodeID`
- [ ] 18.2 Enforce the case rule and one declaration per scope (grammar §6 rules 1 and 9)
- [ ] 18.3 Test the undeclared-name and wrong-case scenarios

## 19. Semantic analysis: prelude and subset

- [ ] 19.1 Build the predefined names of grammar §4.10 into the prelude
- [ ] 19.2 Reject constructs outside the core subset with "not supported yet" at their positions
- [ ] 19.3 Test the unsupported-construct scenario for each excluded construct

## 20. Semantic analysis: type model

- [ ] 20.1 Implement `FType`: built-in, nominal, tuple, list, dict, optional, function and type-parameter types
- [ ] 20.2 Implement subtyping through declared conformances, with the variance rules of grammar §4.10
- [ ] 20.3 Test subtyping and variance with unit tests

## 21. Type checking: expressions

- [ ] 21.1 Check literals, names, operators on `Fixnum` and `Bool`, `==`, `!=` and `is`
- [ ] 21.2 Check calls of non-generic functions with positional and named arguments, collections, indexing and member access
- [ ] 21.3 Test, including the use-of-`Any` scenario

## 22. Type checking: statements

- [ ] 22.1 Check `let`, `var`, assignments, `if`, `while`, `for`, `break`, `continue` and `return` (grammar §6 rules 5 and 7)
- [ ] 22.2 Infer return types of non-recursive functions, and require them for recursive ones (rule 15)
- [ ] 22.3 Test

## 23. Type checking: patterns and match

- [ ] 23.1 Check patterns and their bindings, including or-patterns (rule 8) and narrowing with `is` and `if let`
- [ ] 23.2 Check `match` exhaustiveness over enums, optionals and `Bool` (rule 20)
- [ ] 23.3 Test, including the non-exhaustive-match scenario

## 24. Type checking: generics

- [ ] 24.1 Check generic declarations against the bounds of their type parameters (rule 17)
- [ ] 24.2 Infer type arguments at calls from left to right, giving lambdas their parameter types
- [ ] 24.3 Test, including the missing-conformance scenario

## 25. Type checking: records, enums and protocols

- [ ] 25.1 Check conformances and required members (rules 21 and 22)
- [ ] 25.2 Resolve overloads by signature (rule 27)
- [ ] 25.3 Test

## 26. Type checking: actors

- [ ] 26.1 Check that effects occur only in handlers, actor functions, `boot` and `test` (rule 3)
- [ ] 26.2 Check `var` field assignments, `send`, `create` and `become` with the behavior types of rules 6, 25 and 26
- [ ] 26.3 Give `boot` its message type `Dict<Fixnum, Actor>`
- [ ] 26.4 Test, including the effect-in-a-pure-function scenario

## 27. Semantic analysis: constants

- [ ] 27.1 Evaluate `const` values at compile time (rule 2) and fold unary minus
- [ ] 27.2 Check literals against the fixnum width of the target (rule 10)
- [ ] 27.3 Test, including the literal-out-of-range scenario for 16-bit

## 28. IR: model and builder

- [ ] 28.1 Define the IR model of uFork `docs/ir.md` with tag, atom and site references and debug ranges
- [ ] 28.2 Implement the instruction builder with `k`, `t` and `f` links and stack-depth tracking
- [ ] 28.3 Test the builder on a hand-written instruction sequence

## 29. Lowering: data

- [ ] 29.1 Lower literals, string literals, symbols, tuples, lists and dicts
- [ ] 29.2 Lower records and enums to custom types and quads, with the pair-list for fields beyond the third
- [ ] 29.3 Test the record and string scenarios of the `ufork-ir-generation` spec

## 30. Lowering: functions

- [ ] 30.1 Lower functions and calls with return addresses, and operators to `alu`, `cmp`, `typeq` and `if`
- [ ] 30.2 Lower lambdas with captured variables, called with `jump`
- [ ] 30.3 Test with IR dumps

## 31. Lowering: control flow and patterns

- [ ] 31.1 Lower `if`, `while`, `for`, `break` and `continue`
- [ ] 31.2 Lower patterns, `match` and failures with the generated reason `kind,site` and `end abort`
- [ ] 31.3 Test the failed-pattern scenario

## 32. Lowering: actor behaviors

- [ ] 32.1 Lower behaviors with state as a pair-list, dispatch over pattern and selector handlers by tag references, and `#no_handler`
- [ ] 32.2 Lower the `Cell#tags` and `at -1` scenarios
- [ ] 32.3 Test with IR dumps

## 33. Lowering: actor effects and entry points

- [ ] 33.1 Lower `send`, `send … via`, `create`, `become`, `var` assignments and `end commit`
- [ ] 33.2 Lower `boot`, `test` and the `#type_check` checks of typed handler parameters
- [ ] 33.3 Test with IR dumps of the fixture of object format §10.1

## 34. IR JSON

- [ ] 34.1 Implement the JSON writer with fixed key order, module-local tag placement, atoms as private definitions and the `"furca"` property
- [ ] 34.2 Write `debug` objects with `src`, `start` and `end`
- [ ] 34.3 Test the debug-range and deterministic-output scenarios
- [ ] 34.4 Add the optional test that loads the IR JSON with uFork's JavaScript loader when `UFORK_SRC` is set

## 35. ELF writer: structure

- [ ] 35.1 Implement the ELF header and section header table for `ELFCLASS32` and `ELFCLASS64` in both byte orders
- [ ] 35.2 Implement string tables and `PROGBITS` sections with alignment
- [ ] 35.3 Test by reading the file back with a test reader

## 36. ELF writer: symbols and relocations

- [ ] 36.1 Implement the symbol table with locals first and `sh_info`
- [ ] 36.2 Implement `Rela` sections, `GROUP` sections with `GRP_COMDAT`, and note sections
- [ ] 36.3 Test by reading the file back with the test reader

## 37. uFork layer

- [ ] 37.1 Implement the word encodings of the three formats (object format §4.1)
- [ ] 37.2 Define the relocation types of object format §4.2 and the processor-specific values of §3.3
- [ ] 37.3 Test the encoding of `end commit` in the three formats against object format §4.1

## 38. Objects: sections and relocations

- [ ] 38.1 Assign quads to `.text.<name>` and `.rodata.<name>` per declaration, in order of execution
- [ ] 38.2 Emit relocations against section symbols, imports, tag blocks and atoms, with zero words
- [ ] 38.3 Test the 14 + 2 relocations of object format §10.2

## 39. Objects: symbols, tag blocks and atoms

- [ ] 39.1 Emit the symbols of object format §5.2 for both profiles
- [ ] 39.2 Emit tag blocks (§5.3), and atoms and `symbol_t` as COMDAT groups (§5.4)
- [ ] 39.3 Test the release-object and atom-group scenarios

## 40. Objects: notes and imports

- [ ] 40.1 Emit the module note (§5.5)
- [ ] 40.2 Emit `.furca.imports` with modules, interface hashes, typed names and aliases (§5.6)
- [ ] 40.3 Test the import-from-assembly scenario at the object level

## 41. Interfaces

- [ ] 41.1 Implement the canonical printer for exported declarations, mixin and default bodies, and hidden names
- [ ] 41.2 Emit `.furca.interface` with origins and its SHA-256 hash (§5.7)
- [ ] 41.3 Test the stable-hash and changed-hash scenarios

## 42. Interfaces: reading

- [ ] 42.1 Parse interface text in the mode where bodies may be omitted
- [ ] 42.2 Enter its declarations into semantic analysis as an imported module
- [ ] 42.3 Test the import-from-a-compiled-module scenario at the library level

## 43. Objects: golden and format tests

- [ ] 43.1 Test the whole 32-bit object of object format §10.1 against §10.2: sections, sizes and symbols
- [ ] 43.2 Test the 16-bit and 64-bit objects with `llvm-readelf` or `readelf` when available, and the test reader otherwise
- [ ] 43.3 Test reproducibility across two build directories

## 44. Driver

- [ ] 44.1 Implement the pipeline in `FurcaDriver`: read, parse, check, lower, write
- [ ] 44.2 Implement the import search (`a.b.c` → `a/b/c.o` in the `-I` directories) and the interface-hash check
- [ ] 44.3 Test the missing-import scenario

## 45. Command line

- [ ] 45.1 Implement `furca compile` with `--target`, `--profile`, `--output`, `--emit-ir`, `--module` and `-I`
- [ ] 45.2 Implement the exit statuses 0, 1 and 2
- [ ] 45.3 Test the scenarios of the `furca-compiler-cli` spec, including a two-module program compiled in dependency order

## 46. Specification feedback

- [ ] 46.1 Fix the gaps and contradictions recorded in groups 17 to 45 in `docs/dev/grammar.md` and `docs/dev/object-format.md`
- [ ] 46.2 Update the status lines and decisions tables of the documents that changed
