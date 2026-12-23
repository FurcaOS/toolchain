## 1. Setup

- [x] 1.1 Create `compile/` with `furca/compile/`, `tests/` and `build/` (ignored), mirroring `link/`; add `compile/run-tests.sh` with the steps `library`, `compile`, `run` and `check` of `link/run-tests.sh`, compiling `link/`'s shared modules first
- [x] 1.2 Write `furca.compile.request`: parse the request directives `file`, `path`, `target`, `profile`, `module`, `search`, `output`, `emit-ir`, `optimize`, `dwarf off` and `end`, with line-numbered errors; test it with a test program
- [x] 1.3 Write `compile/furca-compile`: parse the `furca compile` options plus `--optimize|-O` and `--no-dwarf`, exit 2 on usage errors with the Swift missing-target message, compute the sandbox root, create the output directory, write the request, run `furca-emu`, and map `#compile_failed` to status 1
- [x] 1.4 Write a stub `furca.compile.main` that reads the request and echoes it; link it with `furca-link` and run it through the wrapper to prove the round trip, including a path outside the working directory

## 2. Swift fixtures

- [x] 2.1 Add the test target `FurcaCompileFixtureTests`: for each corpus module, write the tokens, the AST dump, the rendered diagnostics, the IR dump, the IR JSON and the object into `compile/build/` (generated, not committed), plus a fixture list; write with `FURCA_WRITE_COMPILE_FIXTURES=1`, and fail when a committed error expectation is out of date otherwise
- [x] 2.2 Add a token dumper to `FurcaSyntax` for the fixtures, with no change to the compiler's behaviour
- [x] 2.3 Extract the error cases of the Swift tests (`FurcaSyntaxTests`, `FurcaSemaTests`, `FurcaDriverTests`) into `compile/tests/errors/<target>/*.furca`, recorded by the test helpers, plus hand-written source-issue and import cases, with the expected standard error and exit status written by the fixture test
- [x] 2.4 Define the corpus list (compiler fixtures, `link/` modules, `link/tests/examples`, error files; `compile/` modules once they exist) and the target-and-profile matrix of the design

## 3. Source and diagnostics

- [x] 3.1 Write `furca.compile.source`: decode the file's bytes as UTF-8 into code points with a cursor, the line table, and the issues of grammar §3.1 with the Swift compiler's messages and offsets
- [x] 3.2 Write `furca.compile.diag`: the engine in report order, and the renderer `<file>:<line>:<column>: error|warning|note: <message>` with the source line and caret, columns in code points
- [x] 3.3 Test the issue cases (invalid UTF-8, BOM, control characters, tabs before the caret) against the Swift renderer's output in the error fixtures

## 4. Lexer

- [x] 4.1 Write `furca.compile.token` and `furca.compile.lex`: identifiers, keywords, operators, punctuation and comments, as `Lexer.swift`
- [x] 4.2 Write `furca.compile.lex_lit`: number literals in every base with their range errors, characters, strings with escapes, atoms, as `Lexer+Literals.swift`
- [x] 4.3 Write `furca.compile.semicolons`: semicolon insertion as `SemicolonInsertion.swift`
- [x] 4.4 Write a token dump test program and compare every corpus module's tokens and lexer diagnostics with the fixtures

## 5. Syntax tree

- [x] 5.1 Write `furca.compile.ast`: the node enums and records of `AST/` with source ranges
- [x] 5.2 Write `furca.compile.ast_dump`, printing exactly what `ASTDumper.swift` prints

## 6. Parser: module and declarations

- [x] 6.1 Write `furca.compile.parse`: the token stream, expectation, error reporting and the recovery of `Parser.swift`
- [x] 6.2 Write `furca.compile.parse_module` and `parse_decl`: imports, exports, constants, type aliases, records, enums, as `Parser+Module.swift` and `Parser+Functions.swift`
- [x] 6.3 Compare the AST dumps of the corpus modules that use only these declarations

## 7. Parser: types, patterns and functions

- [x] 7.1 Write `furca.compile.parse_type` as `Parser+Types.swift`
- [x] 7.2 Write the pattern rules of `furca.compile.parse_expr` as `Parser+Patterns.swift`
- [x] 7.3 Write the parameter, function and lambda rules of `parse_expr` as `Parser+Functions.swift`

## 8. Parser: expressions and statements

- [x] 8.1 Write the expression rules of `furca.compile.parse_expr`: precedence, postfix forms, `create`, `await`, `if` and `match` expressions, as `Parser+Expressions.swift`
- [x] 8.2 Write the block and statement rules of `parse_expr` as `Parser+Statements.swift`

## 9. Parser: actors and protocols

- [x] 9.1 Write the actor bodies of `parse_expr` and the actor, mixin, protocol, `boot` and `test` declarations of `parse_decl` as `Parser+Actors.swift`, `Parser+Protocols.swift` and `Parser+Statements.swift`
- [x] 9.2 Compare the AST dumps and parser diagnostics of every corpus module and every syntax error fixture

## 10. Checkpoint: running time

- [x] 10.1 Measure lexing and parsing of the largest corpus module in `furca-emu` with `--stats`, extrapolate the bootstrap, and record it in the design; stop for a decision if it exceeds four hours

## 11. Interfaces and imports

- [x] 11.1 Write `furca.compile.canonical` and `interface_print` as `CanonicalText.swift` and `InterfacePrinter.swift`, with the SHA-256 interface hash from `furca.link.sha256`
- [x] 11.2 Write `furca.compile.interface_read` as `InterfaceReader.swift`, reading `.furca.interface` through `furca.link.objects`
- [x] 11.3 Load imports as `Driver.loadImports`: the search path in order, the messages for a missing module, an unreadable object and a stale interface
- [x] 11.4 Test the printed interface and hash of every corpus module against the `.furca.interface` sections of the Swift objects

## 12. Semantic analysis: types and symbols

- [x] 12.1 Write `furca.compile.types` and `type_system`: the types of grammar §4.10, subtyping, variance and optionals, as `Types.swift` and `TypeSystem.swift`
- [x] 12.2 Write `furca.compile.symbols` (with the model of `SemanticModel.swift`), `prelude` and `const_value` as `Symbols.swift`, `Prelude.swift` and `ConstValue.swift`
- [x] 12.3 Write `furca.compile.subset`: the rejection of constructs outside the core subset with the Swift messages

## 13. Semantic analysis: resolution

- [x] 13.1 Write `furca.compile.resolve` as `Resolver.swift`: scopes, name resolution, rules 1 and 9, in the same order of visits
- [x] 13.2 Compare the diagnostics of the resolution error fixtures

## 14. Semantic analysis: checker, declarations and statements

- [x] 14.1 Write `furca.compile.check` (state, context and the helpers that only read the model) and `check_decl` as `Checker.swift` and `Checker+Declarations.swift`
- [x] 14.2 Write the rules of `Checker+Statements.swift` in `furca.compile.check_expr`, which holds every rule that checks code, since they call each other
- [x] 14.3 Write `furca.compile.check_const` as `Checker+Constants.swift`, with the fixnum width of the target

## 15. Semantic analysis: expressions, calls, patterns and await

- [x] 15.1 Write `furca.compile.check_expr` as `Checker+Expressions.swift`
- [x] 15.2 Write the rules of `Checker+Calls.swift` in `check_expr`: generic calls, protocol bounds, overloads and ambiguity
- [x] 15.3 Write the exhaustiveness of `Checker+Patterns.swift` as `furca.compile.check_pat`, and its pattern rules and those of `Checker+Await.swift` in `check_expr`
- [x] 15.4 Write `furca.compile.sema` as `Sema.swift` and `SemanticModel.swift`, and compare the diagnostics of every corpus module and every error fixture

## 16. IR model

- [x] 16.1 Write `furca.compile.ir`: values, instructions with `k`, `f`, `debug` and `depth`, definitions, tag blocks, as `IRValue.swift`, `Instruction.swift` and `IRModule.swift`
- [x] 16.2 Write `furca.compile.ir_build` and `ir_dump` as `IRBuilder.swift` and `IRDumper.swift`

## 17. Lowering: data, expressions and statements

- [x] 17.1 Write `furca.compile.lower` as `Lowering.swift`: the state, names, locals and flow
- [x] 17.2 Write `furca.compile.lower_data` as `Lowering+Data.swift`: records, enums, strings as pair-lists, and the other helpers that emit code without lowering an expression (type tests, tag blocks, handler commits)
- [x] 17.3 Write `furca.compile.lower_expr` as `Lowering+Expressions.swift` and `Lowering+Statements.swift`; the rules of 18.1 to 18.3 recurse into these, so they share the module

## 18. Lowering: functions, patterns, actors and await

- [x] 18.1 Write functions in `furca.compile.lower_expr` as `Lowering+Functions.swift`, including local functions that capture and stack indices beyond the machine's range
- [x] 18.2 Write patterns in `furca.compile.lower_expr` as `Lowering+Patterns.swift`, with the generated aborts of object format §8.7
- [x] 18.3 Write actors and `await` in `furca.compile.lower_expr` as `Lowering+Actors.swift` and `Lowering+Await.swift`
- [x] 18.4 Compare the IR dumps of every corpus module

## 19. IR JSON

- [x] 19.1 Write `furca.compile.ir_json` as `IRJSONWriter.swift`, with its string escaping, number formatting, debug ranges and the `"furca"` property
- [x] 19.2 Compare the IR JSON of every corpus module in both profiles

## 20. Object writer

- [x] 20.1 Write `furca.compile.elf_write`: the ELF writer of `UForkELF/ELF.swift` and `ByteWriter.swift` for all three word formats, reusing `furca.link.bytes`
- [x] 20.2 Write `furca.compile.object_write` as `ObjectWriter.swift` and `ObjectWriter+ELF.swift`: sections per declaration, symbols, relocations, tag blocks, atom groups, the module note, `.furca.imports` and `.furca.interface`
- [x] 20.3 Compare the objects of every corpus module in both profiles

## 21. Driver and end to end

- [x] 21.1 Write `furca.compile.driver` and the real `main` as `Driver.swift`: the pipeline, the module name and base name, the outputs, and the exit through `#compile_failed`
- [x] 21.2 Run the full matrix through `compile/furca-compile` and compare standard error, exit status, objects and IR JSON with `furca compile`; register it in `compile/run-tests.sh`
- [x] 21.3 Test the two Foundation messages up to their colon, an unreadable input, an unknown option and an internal error

## 22. Bootstrap

- [x] 22.1 Write `compile/bootstrap.sh`: compile `link/`'s shared modules and `compile/` with `furca compile`, link stage 1 with `furca-link`, compile again with stage 1 and `--no-dwarf`, compare objects, and print the first differing module, offset and section
- [x] 22.2 Reach the fixed point, fixing the Furca compiler, the Swift compiler or the emulator as needed, each fix with a test; add `compile/` modules to the corpus
- [x] 22.3 Check that `link/bootstrap.sh` still reaches its fixed point and `link/run-tests.sh` passes

## 23. Optimizer: framework and verifier

- [x] 23.1 Add `--optimize` to the driver: run `furca.compile.opt` between lowering and writing; leave the IR unchanged without it
- [x] 23.2 Write `furca.compile.opt_verify`: links resolve, depths agree along every edge, no `end`, `if` or `jump` gains a continuation; a failure aborts with an internal reason
- [x] 23.3 Write the round loop, at most 16 rounds until nothing changes, and the removal of dead instructions

## 24. Optimizer: passes

- [x] 24.1 Write jump threading
- [x] 24.2 Write constant folding for `alu` and `cmp` on fixnum constants: exact results that fit the target's fixnum only, and never a division by 0
- [x] 24.3 Write the stack peepholes: `push x, drop 1`, `dup 1, drop 1`, merged drops, `pick 1` as `dup 1`, and `roll 1` and `roll -1` removed
- [x] 24.4 Write sharing by hash-consing bottom up; in debug builds, merge only instructions with equal debug ranges
- [x] 24.5 Test each pass on small IR inputs with expected IR dumps, including the division by 0 and debug versus release sharing

## 25. Optimizer: checks

- [x] 25.1 Run every runnable corpus program unoptimized and optimized in `furca-emu`, compare output and ending, and record the instruction counts of `--stats`
- [x] 25.2 Add `--optimize-check` to the bootstrap: compile the compiler with `--optimize`, link it, and compile the corpus to the bytes of stage 0
- [x] 25.3 Test determinism: two optimized compiles give the same bytes

## 26. DWARF: foundations

- [x] 26.1 Write `furca.compile.md5` next to `furca.link.sha256`, tested on the RFC 1321 vectors
- [x] 26.2 Write `furca.compile.dwarf`: LEB128, forms, abbreviations, inline strings, sections and their relocations against existing symbols, and the vendor codes of base §8.2
- [x] 26.3 Make the object writer add DWARF sections after all others, with their names last in `.shstrtab` and no symbols; honour `dwarf off` from `--no-dwarf`
- [x] 26.4 Write `compile/tests/lib/without_dwarf.furca` and check every corpus module's debug object against its `--no-dwarf` object

## 27. DWARF: debug side table

- [x] 27.1 Extend lowering with a side table: subprogram ranges and nesting, statement starts, prologue ends, without changing any instruction
- [x] 27.2 Record the variables of each body with their slots and ranges, handler parameters, actor fields, captures and folded constants
- [x] 27.3 Record fault sites with their kind and source text, behaviour state fields, conformances, and protocol tags

## 28. DWARF: line table

- [x] 28.1 Write `furca.compile.dwarf_line`: header, the file entry with path, MD5 and source text, rows with `DW_LNE_UFORK_set_extent`, `is_stmt`, `prologue_end`, and generated code at the declaration
- [x] 28.2 Check every corpus module's rows against the `debug` ranges of the Swift IR JSON fixtures

## 29. DWARF: declarations and locations

- [x] 29.1 Write `furca.compile.dwarf_info`: the compilation unit, subprograms with calling conventions, continuations, and constants
- [x] 29.2 Add class, structure and interface types with members, inheritance, `DW_AT_UFORK_behavior`, `DW_AT_UFORK_type_quad` and `DW_AT_UFORK_tag`
- [x] 29.3 Write `furca.compile.dwarf_loc`: the locations of base §8.5, location lists in `.debug_loclists` and `DW_AT_const_value`
- [x] 29.4 Add the fault entries of base §8.7

## 30. DWARF: frames and dumps

- [x] 30.1 Write `furca.compile.dwarf_frame`: CIEs for message, reply and call frames, and FDEs with `DW_CFA_def_cfa_offset` at every change of depth
- [x] 30.2 Write `furca.compile.dwarf_dump` for tests; check frames against the IR depths for every corpus module
- [x] 30.3 Compare the dump of `examples/hello` with base §10.3, and record the reviewed dump as a fixture

## 31. Linker: DWARF in images

- [x] 31.1 Read `.debug_*` and `.rela.debug_*` in the linker's object reader, and keep them through collection
- [x] 31.2 Concatenate the DWARF sections in layout order, apply the relocations against image addresses and tags, rebase the offsets between DWARF sections (unit headers, the leading offsets of each unit's DIE, FDE CIE pointers), and write tombstones for dropped sections
- [x] 31.3 Write the DWARF sections into debug images, not into release images; check the image build id is unchanged by them
- [x] 31.4 Test the debug image of `examples/hello`, a dropped function's tombstone, and objects without DWARF; check `link/bootstrap.sh` and the agreement with stage 0

## 32. Linker: DWARF in shared objects

- [x] 32.1 Write DWARF into debug shared objects as addendum §11.3: addresses relative to 0, tag positions, `DW_AT_linkage_name` on interface types of blocks
- [x] 32.2 Test the `examples.cell` library, and update the debug-versus-release scenarios of the linker tests

## 33. DWARF: generic readers and stage 2

- [x] 33.1 Make sure `furca-emu` loads debug images and shared objects with DWARF; fix it if not
- [x] 33.2 Run `llvm-dwarfdump --verify`, `llvm-dwarfdump --all` and `llvm-readelf --all` on every debug image and shared object of the corpus; list the expected vendor-code warnings, and fail on any other
- [x] 33.3 Extend the bootstrap: stage 1 compiles with DWARF, the Furca linker links stage 2, `llvm-dwarfdump --verify` reads it, and it is installed as `compile/build/furca-compile.elf`

## 34. CI

- [x] 34.1 Add `.github/workflows/self-hosted-compiler.yml` on macOS and Linux: build the Swift compiler and release `furca-emu`, install LLVM, run `compiler` fixture tests, `link/bootstrap.sh`, `compile/run-tests.sh` and `compile/bootstrap.sh --optimize-check`; keep the stage images as artifacts
- [x] 34.2 Trigger it on changes to `compile/`, `link/`, `compiler/` and `emu/`; add `compile/tests/**` to the compiler workflow's paths

## 35. Documentation

- [x] 35.1 Write `compile/README.md`: building, the wrapper and its options, `--optimize`, `--no-dwarf`, the request, the tests and the bootstrap
- [x] 35.2 Describe the optimizer in grammar §7, and record what implementing DWARF made precise in base §8 with a new draft
