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

- [x] 8.1 Define `NodeID`, `SourceRange` and the node types for modules, declarations and types
- [x] 8.2 Define the node types for statements, expressions and patterns, as `Sendable` value types
- [x] 8.3 Implement a tree dumper for golden tests, and test it on a hand-built tree

## 9. Parser: modules and simple declarations

- [x] 9.1 Implement the parser core: token cursor, `expect`, diagnostics, `NodeID` allocation
- [x] 9.2 Parse modules, imports with typed items, exports, `const` and `type` declarations
- [x] 9.3 Test with golden dumps

## 10. Parser: types and patterns

- [x] 10.1 Parse types (grammar §4.10), splitting `>>` and `>>>` inside type arguments
- [x] 10.2 Parse patterns (grammar §4.9): bindings, literals, tuples, lists, records, `is`, `$x`, or-patterns
- [x] 10.3 Test the nested-type-arguments scenario and each pattern form

## 11. Parser: operator expressions

- [x] 11.1 Parse primary expressions: literals, names, grouping and tuples, lists and dicts
- [x] 11.2 Parse binary and unary operators with a Pratt parser for the precedences of grammar §4.8, rejecting chained comparisons
- [x] 11.3 Test precedences, the grouping-and-tuples scenario and the chained-comparison scenario

## 12. Parser: postfix and compound expressions

- [x] 12.1 Parse calls with named arguments, member access, indexing and `|>`
- [x] 12.2 Parse lambdas (extending to the right), `create`, and `if` and `match` expressions
- [x] 12.3 Test with golden dumps, including grammar §5 rules 7 and 8

## 13. Parser: functions, records and enums

- [x] 13.1 Parse functions with type parameters and bounds, parameters with defaults, return types and `=` bodies
- [x] 13.2 Parse records and enums with fields, methods and conformances
- [x] 13.3 Test with golden dumps

## 14. Parser: protocols

- [x] 14.1 Parse protocols with `at`, handler, method and event members, and default bodies
- [x] 14.2 Parse projections `protocol P = Q { a, b }`
- [x] 14.3 Test with golden dumps

## 15. Parser: actors and mixins

- [x] 15.1 Parse actors and mixins with state parameters, conformances, `with` clauses and `let` and `var` fields
- [x] 15.2 Parse pattern, selector and event handlers with guards (grammar §5 rule 4)
- [x] 15.3 Test with golden dumps

## 16. Parser: statements and entry points

- [x] 16.1 Parse `let`, `var`, assignments, `return`, `break`, `continue`, `while` and `for`
- [x] 16.2 Parse `send … to … via`, `emit`, `become`, `abort`, `assert` and `await … else`
- [x] 16.3 Parse `boot` and `test`
- [x] 16.4 Test with golden dumps, including grammar §5 rule 10

## 17. Parser: recovery and conformance

- [x] 17.1 Implement recovery at the next `;` or `}` of the enclosing statement or declaration
- [x] 17.2 Test the two-independent-errors scenario
- [x] 17.3 Test that every fixture of grammar §8 parses without diagnostics, and fix the parser or, with a note, the grammar

## 18. Semantic analysis: names

- [x] 18.1 Implement scopes and declaration tables, and resolve names to declarations in side tables keyed by `NodeID`
- [x] 18.2 Enforce the case rule and one declaration per scope (grammar §6 rules 1 and 9)
- [x] 18.3 Test the undeclared-name and wrong-case scenarios

## 19. Semantic analysis: prelude and subset

- [x] 19.1 Build the predefined names of grammar §4.10 into the prelude
- [x] 19.2 Reject constructs outside the core subset with "not supported yet" at their positions
- [x] 19.3 Test the unsupported-construct scenario for each excluded construct

## 20. Semantic analysis: type model

- [x] 20.1 Implement `FType`: built-in, nominal, tuple, list, dict, optional, function and type-parameter types
- [x] 20.2 Implement subtyping through declared conformances, with the variance rules of grammar §4.10
- [x] 20.3 Test subtyping and variance with unit tests

## 21. Type checking: expressions

- [x] 21.1 Check literals, names, operators on `Fixnum` and `Bool`, `==`, `!=` and `is`
- [x] 21.2 Check calls of non-generic functions with positional and named arguments, collections, indexing and member access
- [x] 21.3 Test, including the use-of-`Any` scenario

## 22. Type checking: statements

- [x] 22.1 Check `let`, `var`, assignments, `if`, `while`, `for`, `break`, `continue` and `return` (grammar §6 rules 5 and 7)
- [x] 22.2 Infer return types of non-recursive functions, and require them for recursive ones (rule 15)
- [x] 22.3 Test

## 23. Type checking: patterns and match

- [x] 23.1 Check patterns and their bindings, including or-patterns (rule 8) and narrowing with `is` and `if let`
- [x] 23.2 Check `match` exhaustiveness over enums, optionals and `Bool` (rule 20)
- [x] 23.3 Test, including the non-exhaustive-match scenario

## 24. Type checking: generics

- [x] 24.1 Check generic declarations against the bounds of their type parameters (rule 17)
- [x] 24.2 Infer type arguments at calls from left to right, giving lambdas their parameter types
- [x] 24.3 Test, including the missing-conformance scenario

## 25. Type checking: records, enums and protocols

- [x] 25.1 Check conformances and required members (rules 21 and 22)
- [x] 25.2 Resolve overloads by signature (rule 27)
- [x] 25.3 Test

## 26. Type checking: actors

- [x] 26.1 Check that effects occur only in handlers, actor functions, `boot` and `test` (rule 3)
- [x] 26.2 Check `var` field assignments, `send`, `create` and `become` with the behavior types of rules 6, 25 and 26
- [x] 26.3 Give `boot` its message type `Dict<Fixnum, Actor>`
- [x] 26.4 Test, including the effect-in-a-pure-function scenario

## 27. Semantic analysis: constants

- [x] 27.1 Evaluate `const` values at compile time (rule 2) and fold unary minus
- [x] 27.2 Check literals against the fixnum width of the target (rule 10)
- [x] 27.3 Test, including the literal-out-of-range scenario for 16-bit

## 28. IR: model and builder

- [x] 28.1 Define the IR model of uFork `docs/ir.md` with tag, atom and site references and debug ranges
- [x] 28.2 Implement the instruction builder with `k`, `t` and `f` links and stack-depth tracking
- [x] 28.3 Test the builder on a hand-written instruction sequence

## 29. Lowering: data

- [x] 29.1 Lower literals, string literals, symbols, tuples, lists and dicts
- [x] 29.2 Lower records and enums to custom types and quads, with the pair-list for fields beyond the third
- [x] 29.3 Test the record and string scenarios of the `ufork-ir-generation` spec

## 30. Lowering: functions

- [x] 30.1 Lower functions and calls with return addresses, and operators to `alu`, `cmp`, `typeq` and `if`
- [x] 30.2 Lower lambdas with captured variables, called with `jump`
- [x] 30.3 Test with IR dumps

## 31. Lowering: control flow and patterns

- [x] 31.1 Lower `if`, `while`, `for`, `break` and `continue`
- [x] 31.2 Lower patterns, `match` and failures with the generated reason `kind,site` and `end abort`
- [x] 31.3 Test the failed-pattern scenario

## 32. Lowering: actor behaviors

- [x] 32.1 Lower behaviors with state as a pair-list, dispatch over pattern and selector handlers by tag references, and `#no_handler`
- [x] 32.2 Lower the `Cell#tags` and `at -1` scenarios
- [x] 32.3 Test with IR dumps

## 33. Lowering: actor effects and entry points

- [x] 33.1 Lower `send`, `send … via`, `create`, `become`, `var` assignments and `end commit`
- [x] 33.2 Lower `boot`, `test` and the `#type_check` checks of typed handler parameters
- [x] 33.3 Test with IR dumps of the fixture of object format §10.1

## 34. IR JSON

- [x] 34.1 Implement the JSON writer with fixed key order, module-local tag placement, atoms as private definitions and the `"furca"` property
- [x] 34.2 Write `debug` objects with `src`, `start` and `end`
- [x] 34.3 Test the debug-range and deterministic-output scenarios
- [x] 34.4 Add the optional test that loads the IR JSON with uFork's JavaScript loader when `UFORK_SRC` is set

## 35. ELF writer: structure

- [x] 35.1 Implement the ELF header and section header table for `ELFCLASS32` and `ELFCLASS64` in both byte orders
- [x] 35.2 Implement string tables and `PROGBITS` sections with alignment
- [x] 35.3 Test by reading the file back with a test reader

## 36. ELF writer: symbols and relocations

- [x] 36.1 Implement the symbol table with locals first and `sh_info`
- [x] 36.2 Implement `Rela` sections, `GROUP` sections with `GRP_COMDAT`, and note sections
- [x] 36.3 Test by reading the file back with the test reader

## 37. uFork layer

- [x] 37.1 Implement the word encodings of the three formats (object format §4.1)
- [x] 37.2 Define the relocation types of object format §4.2 and the processor-specific values of §3.3
- [x] 37.3 Test the encoding of `end commit` in the three formats against object format §4.1

## 38. Objects: sections and relocations

- [x] 38.1 Assign quads to `.text.<name>` and `.rodata.<name>` per declaration, in order of execution
- [x] 38.2 Emit relocations against section symbols, imports, tag blocks and atoms, with zero words
- [x] 38.3 Test the 14 + 2 relocations of object format §10.2

## 39. Objects: symbols, tag blocks and atoms

- [x] 39.1 Emit the symbols of object format §5.2 for both profiles
- [x] 39.2 Emit tag blocks (§5.3), and atoms and `symbol_t` as COMDAT groups (§5.4)
- [x] 39.3 Test the release-object and atom-group scenarios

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
