## Context

The Furca toolchain has three parts:

- The Swift compiler (`compiler/`, about 12,900 lines without the stage-0 linker). Its pipeline is `SourceFile` → lexer and parser → semantic analysis → `Lowering.lower` → `ObjectWriter` and `IRJSONWriter`.
- The Furca linker (`link/`, 4,569 lines of Furca). It runs as a static image in `furca-emu`, reads a request on standard input, and reads and writes files through the file-system device. It reached its fixed point with the Swift linker as stage 0.
- `furca-emu`. It runs about 22 million uFork instructions a second on an Apple M3 Pro, roughly 45 ns each, and has no JIT.

The new compiler follows the linker's pattern and reuses its library modules. Facts that shape the design:

- The Swift compiler prints diagnostics **in the order it reports them**, not sorted (`DiagnosticEngine.rendered`). Same output therefore means the same traversal order.
- The Swift compiler has dumpers for the AST (`ASTDumper`) and the IR (`IRDumper`). They can serve as oracles for each stage, not only for the final bytes.
- Swift's `Dictionary` iteration order changes from run to run, so wherever output depends on a collection, the Swift code already sorts it, or objects would not be reproducible. The port copies that order.
- The file-system device makes no directories and resolves paths below the directories given with `--fs`.
- Base §8 specifies the DWARF of a debug object completely: line table, declarations, variable locations, frames and fault entries. The Furca linker does not handle `.debug_*` sections yet, and the Swift compiler writes none (`elf-object-emission`, "No debug information yet").
- The core subset has no events and no `Requestor` or `Service` actors. String `==` compares identity, so text is compared with `equal`. Arrays are lists. The linker's `Bytes` is a balanced tree of 32-bit chunks, readable through a `Cursor`.

## Goals / Non-Goals

**Goals:**

- A compiler in Furca whose objects, IR JSON, diagnostics and exit statuses equal those of the Swift compiler for every input, DWARF aside.
- DWARF 5 in debug objects as base §8 specifies, carried into debug images and shared objects by the Furca linker.
- `--optimize`, which shrinks the IR and the instructions run without changing behaviour.
- A bootstrap that proves the first goal on the compiler's own sources.
- Checks at every stage, so that a difference is found where it starts, not only in the final bytes.

**Non-Goals:**

- An optimizer or DWARF in the Swift compiler (see the proposal).
- A debugger that reads the DWARF.
- Language growth beyond the core subset.
- Speed, beyond keeping the bootstrap within a few hours.

## Decisions

### A port, not a redesign

Each Swift source file group becomes one or a few Furca modules with the same algorithms, the same order of traversal and the same messages. Example: `Parser+Expressions.swift` becomes `furca.compile.parse_expr`.

Diagnostics come out in report order, so a different structure would report the same errors in a different order. A port also lets each Furca module be checked against its Swift counterpart.

- **Alternative: a fresh design in an idiomatic Furca style.** Rejected: equality of diagnostic order and of error recovery would then have to be engineered back in.
- **Alternative: sort diagnostics by position in both compilers.** Kept as a fallback only (see Open Questions). It changes Swift's output, and errors from one statement would still depend on recovery order.

Where Swift relies on its own semantics, the port makes them explicit:

- Integer overflow: Swift traps, so the Swift code checks ranges before arithmetic. The port checks in the same places.
- Text is in code points: columns, ranges in the IR JSON, and the length checks of the lexer.
- The `String` escaping and number formatting of `IRJSONWriter` and `InterfacePrinter` are written by hand, so the port copies them character for character.

### Module layout

`compile/furca/compile/`, modules `furca.compile.*`, mirroring `link/furca/link/`:

| Swift | Furca modules |
|---|---|
| `FurcaSyntax/Source`, `Diagnostics` | `source` (bytes, UTF-8 decoding, line table, issues), `diag` (engine, renderer) |
| `FurcaSyntax/Lexer` | `token`, `lex`, `lex_lit`, `semicolons` |
| `FurcaSyntax/AST` | `ast` (one enum per node kind), `ast_dump` |
| `FurcaSyntax/Parser` | `parse` (state, cursor, errors, recovery), `parse_type`, `parse_expr` (expressions, patterns, statements, functions, actor bodies), `parse_decl` (declarations, records, enums, protocols, actors, `boot`, `test`), `parse_module` (imports, entry point) |
| `FurcaSema` | `types`, `type_system`, `symbols` (symbols and the semantic model), `prelude`, `const_value`, `resolve`, `subset`, `check` (state, context, and the helpers that only read the model), `check_decl` (rules 17, 21, 22, 26), `check_pat` (exhaustiveness), `check_const`, `check_expr` (every rule that checks code: statements, expressions, calls, patterns, `await`), `sema` |
| `FurcaIR` | `ir` (module, values, instructions), `ir_build`, `ir_dump`, `lower` (state, names, locals, flow), `lower_data` (what emits code without lowering expressions: data, type tests, tags, handler commits), `lower_expr` (expressions, statements, functions, patterns, actors, `await` and the module), `ir_json` |
| optimizer (new) | `opt`, `opt_verify` |
| DWARF (new) | `debug` (the side table that lowering fills), `debug_flow` (what each instruction belongs to, from the finished IR), `md5`, `dwarf` (encodings, abbreviations, strings), `dwarf_line`, `dwarf_info`, `dwarf_loc`, `dwarf_frame`, `dwarf_dump` (for tests) |
| the linker (`link/`), DWARF in its files (new) | `furca.link.debug` (joins and relocates the DWARF sections), `furca.link.patch` (writes many small fields into a section at once) |
| `FurcaDriver`, `UForkELF` | `canonical`, `interface_print`, `interface_read`, `elf_write`, `object_write` (a `Written` result: the object, or the writer's error), `driver` (the pipeline after the reads), `request`, `main` (the reads and writes) |

Furca rejects import cycles, so rules that recurse into each other share a module, even when Swift spreads them over several files. In the parser, a pattern holds an expression after `$`, an expression a block, a lambda or a behavior, and a block statements and local functions: those rules are all `parse_expr`. Sema and lowering split the same way: a module per file group where recursion allows. Lowering recurses through expressions, statements, functions, patterns, actors and `await`, so `lower_expr` holds all of them; `lower` holds the state and `lower_data` the helpers that emit code without lowering an expression. In the checker, statements, expressions, calls, patterns and `await` check each other, so `check_expr` holds them all; what only reads the model (constructors, methods, unification, narrowing, exhaustiveness, constants, conformances) is in `check`, `check_pat`, `check_const` and `check_decl`.

A Furca quirk shapes the code: after `match x { undef => …, v => … }` the checker treats the local `x` as narrowed to its non-optional type for the rest of the block, so code that tests the same optional twice keeps a `Bool` from the first test instead.

Swift's mutable structs (the parser, the checker, the IR builder) become a state record that each function takes and returns with its result, in a small result record per kind of result: Furca infers no type arguments into a generic record's constructor.

The compiler imports the linker's `furca.link.text`, `map`, `bytes`, `sha256`, `io`, `result`, `elf` and `objects` from `link/`, rather than copying them.

- An addition that both programs need goes into the linker's module.
- `link/bootstrap.sh` must still reach its fixed point after such a change.
- **Alternative: a shared library directory.** It would rename modules the linker's fixed point depends on. Deferred to a later change.

### Running in furca-emu, behind a wrapper with Swift's command line

`compile/furca-compile` accepts `FILE --target T --profile P --output DIR --emit-ir --module M -I DIR... --optimize|-O`. It works in this order:

1. **Usage checks.** It handles usage errors itself: exit status 2, with the Swift compiler's message `error: a target is required: --target js|rust|fpga|os` for a missing target.
2. **Sandbox root.** It chooses the root of the file-system device: the deepest directory that contains the input, every `-I` directory and the output directory.
3. **Request.** It writes the request on standard input, ending with `end` as for the linker:
   - `file` (the name as the user wrote it, used in messages);
   - `dwarf off`, only for `--no-dwarf`, a test option documented as such;
   - `path` (the same file, relative to the root);
   - `target`, `profile`, `module`, `search`, `output`, `emit-ir` and `optimize`.
4. **Output directory.** It creates the output directory, as the Swift driver does, because the device makes none.
5. **Run.** It runs the compiler image with `--fail-on-abort` and quotas sized for the bootstrap.
6. **Diagnostics and status.** It moves the program's standard output, which holds the rendered diagnostics, to its own standard error.
   - When the program aborts with `#compile_failed`, it drops the emulator's one abort line and exits with 1.
   - Any other abort or emulator error is an internal error: it prints everything and keeps the emulator's status.

The image is `compile/build/furca-compile.elf`, which `compile/bootstrap.sh` makes.

**Alternative: a new emulator option mapping abort reasons to exit statuses.** It needs an emulator change for one script's convenience. The wrapper's filter is a single, exact line.

### Same messages, with two named exceptions

Two Swift messages carry text from Foundation:

- the reason after `cannot write the output: `;
- the error of `ObjectWriter.write`, which carries Swift's description of the error.

For these, the Furca compiler only has to match the text up to the colon. Every other message is fixed text with names and numbers, and is matched exactly.

### DWARF in debug objects, compared without it

The Swift compiler writes no DWARF, so a Furca debug object cannot equal a Swift debug object byte for byte. Two rules restore an exact comparison:

1. **The DWARF writer only adds.** It runs after the object's other sections are fixed. Its sections, `.debug_*` and `.rela.debug_*`, come after all others in the section table, and their names after all others in `.shstrtab`. It adds no symbols.
2. **`--no-dwarf` leaves it out.** A debug object compiled with `--no-dwarf` equals the Swift compiler's byte for byte. The agreement tests and the bootstrap compare debug objects this way, and release objects directly.

A test tool, `compile/tests/lib/without_dwarf.furca`, reads two objects with the linker's ELF reader. It checks that they differ only in the DWARF sections, their names, and the header fields that count and place sections. It runs on every corpus module, comparing the default debug output with the `--no-dwarf` output, so that the DWARF writer is shown to leave the rest untouched.

**What the DWARF needs that the IR does not hold.** Lowering produces a side table next to the IR, and leaves the instructions and their order unchanged:

- the variables of each body, with their slots and the instruction ranges where those slots hold;
- statement starts and prologue ends;
- the range of each subprogram, and the nesting of continuations;
- fault sites, with their kind and the source text of what failed;
- the state fields of behaviours, and the tags of protocols.

The DWARF writer reads the IR, this table and the `depth` of each instruction:

- the frames come from the depths;
- variables whose slot changes get location lists;
- the source text goes into the line table's file entry (`DW_LNCT_LLVM_source`) unless the build leaves it out, with the MD5 that DWARF requires.

The Furca code needs an MD5 module, which sits next to `sha256`.

**No symbols, so no offsets to relocate between DWARF sections.** A relocation needs a symbol, and new local symbols for the `.debug_*` sections would come before every global symbol and renumber them, so the object would no longer equal its `--no-dwarf` twin. The DWARF therefore refers only to what the object already names:

- addresses (`DW_AT_low_pc`, range and location lists, `DW_LNE_set_address`, FDE locations) relocate against the symbol of their declaration, with the offset in the section as the addend; tags against the symbol of their tag block;
- strings are inline, `DW_FORM_string`, so there is no `.debug_str`; the line table's paths too;
- location and range lists are reached by index, `DW_FORM_loclistx` and `DW_FORM_rnglistx`, from the bases of the unit;
- the few offsets from one DWARF section into another are written for the object alone, as if its part began each section: the `debug_abbrev_offset` of the unit header, and `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base`, which are the first attributes of the unit's DIE, in that order, in `DW_FORM_sec_offset`; and the CIE pointers of the FDEs in `.debug_frame`. The linker rebases them (below).

**Alternative: section symbols for the DWARF sections.** Rejected: they renumber the global symbols, so the DWARF would change the rest of the object. **Alternative: new relocation types, or a rule for symbol 0, that name a DWARF section.** Rejected: it changes the object format for five offsets per unit that the linker can find itself.

**Alternative: equality after stripping, with no `--no-dwarf`.** Comparing section by section after removing DWARF would need its own ELF rewriting with the Swift writer's layout rules. That is more code than an option that skips one writer, and gives a weaker check.

### DWARF checks without an oracle

1. **Golden.** The compilation unit of base §10.3 for `examples/hello`, dumped by `dwarf_dump`, must match the document's listing. Where the listing is incomplete, the dump is reviewed and recorded as the fixture.
2. **Rows against the Swift IR JSON.** For every corpus module, each instruction's row (line, column and `DW_LNE_UFORK_set_extent`) must agree with the `debug` range that the Swift compiler's IR JSON gives the same instruction. These ranges come from the oracle, so the line table is checked against Swift after all.
3. **Frames against depths.** The CFA offsets of `.debug_frame` must follow the `depth` of the IR at every instruction.
4. **Generic readers on linked files.** `llvm-dwarfdump --verify`, `llvm-dwarfdump --all` and `llvm-readelf --all` must read every debug image and shared object of the corpus.
   - They run on linked files only, because generic readers cannot apply uFork relocations in objects (base §8.1).
   - Warnings about vendor codes are expected and listed. Any other warning is a failure.

### The linker carries DWARF

Base §6 step 7 relocates the DWARF of kept sections. A reference to a dropped section gets the tombstone `0xFFFFFFFF`, or `0xFFFFFFFFFFFFFFFF` for 8-byte addresses, as LLD writes it. Step 9 writes the DWARF sections into debug images. Shared objects follow addendum §11.3:

- addresses stay relative to 0;
- `DW_AT_UFORK_tag` holds the position in the block;
- the block's `DW_TAG_interface_type` gets `DW_AT_linkage_name`.

The linker concatenates each `.debug_*` section across objects in layout order and relocates each part against the image. It then rebases the offsets between DWARF sections, which each object writes as if its part began the section: in each unit of `.debug_info`, the `debug_abbrev_offset` of the header and the leading `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base` of the unit's DIE, which it finds through the DIE's abbreviation; in `.debug_frame`, the CIE pointer of each FDE. Each gets the offset of the object's part of the section it points into.

Release images stay without DWARF, and the linker's existing debug-versus-release scenarios now also name the DWARF sections. The Swift stage-0 linker links only Swift objects, which have no DWARF, so it is unchanged.

### Oracles for each stage

A Swift test target, `FurcaCompileFixtureTests`, works like `LinkFixtureTests`. With `FURCA_WRITE_COMPILE_FIXTURES=1` it writes:

- for each corpus module, into `compile/build/fixtures/`: the token list, the AST dump, the rendered diagnostics and the IR dump;
- for each corpus module, target and profile, into `compile/build/corpus/<target>-<profile>/`: the object and the IR JSON, which later corpus modules import;
- a fixture list of what was written;
- for each error case, its expected standard error and exit status, next to it in `compile/tests/errors/`.

Only the error expectations are committed; without the variable, the test fails when one of them is out of date. The rest are build products, which `compile/run-tests.sh` regenerates: committed, they would add some 100 MB to the repository (the IR JSON of `link/` alone is 16 MB per profile), and rewrite megabytes on every compiler change.

File names in the fixtures are relative to the repository root, as when `furca compile` runs there, and the Furca compiler is run the same way.

Furca test programs in `compile/tests/lib/` print the same dumps. `compile/run-tests.sh` compares them, as the linker's runner does. The token and AST stages need small dumpers in the Furca code, about 300 lines, that the final compiler does not use. They allow the front end to be finished and checked before semantic analysis exists.

The **corpus**:

- `compiler/Tests/Fixtures` (examples, std, package);
- every module of `link/` and of `compile/`;
- the test programs of `link/tests/examples`;
- `compile/tests/errors/<target>/`: the failing source texts of the Swift tests, so that the error paths are compared too. The test helpers of `FurcaSyntaxTests` and `FurcaSemaTests` record every text that fails when `FURCA_RECORD_ERROR_CASES` names the directory, under the target whose fixnum width the helper used; fragments of the rule tests are wrapped in a module. Hand-written cases add what no helper sees: source issues (invalid UTF-8, BOM, control and bidi characters, tabs and wide characters before the caret, line breaks) and a missing import.

The list is `compile/tests/corpus.txt`, which both the Swift test and `compile/run-tests.sh` read.

**Matrix:**

- every corpus module for `os` in both profiles;
- the examples also for `js`, `rust` and `fpga`;
- `--emit-ir` everywhere.

### The optimizer works on the in-memory IR

`opt` runs after `Lowering.lower` and before the object and the IR JSON are written, only with `--optimize`. It works on the instruction graph: instructions with `k` and `f` links, and definitions that point into it. It applies these passes in a fixed order, repeated until nothing changes, with a limit of 16 rounds:

1. **Jump threading.** A link to `jump` with a known target, or to an `if` whose condition was pushed as a constant, goes directly to the destination.
2. **Constant folding.** `push a, push b, alu op` and `cmp` on fixnum constants become one `push` when the result fits the target's fixnum (grammar §3.5) and the machine would not fail.
   - `div` by 0 is never folded.
   - Values that may wrap are not folded; only exact results are.
3. **Stack peepholes:**
   - `push x, drop 1` and `dup 1, drop 1` vanish;
   - `drop m, drop n` becomes `drop m+n`;
   - `pick 1` becomes `dup 1`;
   - `roll 1` and `roll -1` vanish, being no-ops in uFork.
4. **Sharing.** Equal instructions with equal successors are merged, bottom up (hash-consing).
   - In a debug build, merging also needs equal debug ranges, so the IR JSON keeps correct source ranges.
   - In a release build, ranges are not written, so they are ignored.
5. **Dead instructions.** Instructions that no definition reaches are removed before writing.

An **IR verifier**, `opt_verify`, checks the result after every round:

- every link resolves;
- the stack depths of the `depth` field agree along every edge;
- no `end` gains a successor.

A failed check is an internal error, never a wrong object.

**Generated aborts.** Their `kind,site` reasons (object format §8.7) keep their kind. The site still points at the instruction that pushes the reason, but after sharing, one site can stand for several sources. The specs allow this explicitly.

**Debug builds** (base §9) run only the passes that keep the DWARF exact:

- jump threading;
- dead instructions;
- the peepholes that remove instructions without changing any depth that a variable's location depends on;
- sharing of instructions with equal debug ranges.

Constant folding in a debug build turns a folded variable's location into `DW_AT_const_value`. The DWARF writer runs after the optimizer and describes the IR as optimized.

**Alternatives:**

- **Optimizing the AST.** Rejected: most redundancy comes from lowering (stack shuffles, repeated abort tails, chains of jumps), which only the IR shows.
- **Optimizing in the linker.** Rejected: across modules is out of scope, and the object format has no room for it.

### The optimizer is checked by running, and by the compiler itself

Without an oracle for optimized bytes, three things check `--optimize`:

1. **Pass tests.** Small IR inputs with expected IR dumps.
2. **Corpus runs.** Every runnable corpus program is linked and run in `furca-emu` twice, unoptimized and optimized. The two runs must print the same output and end the same way. The instruction counts from `--stats` are recorded for each program.
3. **Self-check.** Stage 1 compiles the compiler with `--optimize`, and the result is linked into `stage1-opt`. `stage1-opt` must compile the whole corpus to the same bytes as the Swift compiler. A miscompiling optimizer would almost certainly break this, and the compiler is the largest program available.

### Bootstrap

`compile/bootstrap.sh` works like the linker's:

1. Compile `link/`'s shared modules and `compile/` with the Swift compiler (objects A).
2. Link them with `furca-link` into stage 1.
3. Stage 1 compiles the same sources (objects B).
4. Require A = B, byte for byte. Stage 1 compiles with `--no-dwarf` here, because the Swift objects have none. On a difference, print the first module, offset and section that differ.
5. Stage 1 compiles the sources again with DWARF, and the Furca linker links them into stage 2: a debug image of the compiler with its DWARF. Stage 2 is installed as `compile/build/furca-compile.elf`, after LLVM's tools have read it (`compile/tests/verify_dwarf.sh`).

`--optimize-check` adds the self-check above.

The fixed point is on objects, not only images. Objects are what the Swift compiler would give, so equal objects show that the two compilers agree on the compiler's own code, which uses most of the language.

### Running time

At 45 ns an instruction, the Furca compiler will be slow. The design checks this early, as the linker did (its group 14). Once the lexer and parser exist, a checkpoint measures them on the largest corpus module and extrapolates the bootstrap. If the bootstrap would take more than four hours, work stops for a decision. The choices then are:

- profiling the emulator;
- cheaper data structures in the hot paths;
- a release build of the compiler.

The bootstrap passes `--quota` and `--ram-max` as `furca-link` does.

**Checkpoint (task 10.1).** The largest corpus module, `link/furca/link/dynamic.furca` (20 047 bytes, 3 916 tokens, 21 declarations), in the release build of `furca-emu` with `--stats`:

| Step | Instructions |
|---|---|
| reading the file through the `fs` device | 15.2 M |
| UTF-8 decoding and the line table | 3.8 M |
| lexing and semicolon insertion | 5.3 M |
| parsing | 2.1 M |

The emulator ran at about 21 M instructions a second (47 ns each), so lexing and parsing take 7.4 M instructions, 0.35 s, about 370 instructions a source byte. The compiler and the modules of `link/` it imports will be about 850 KB of Furca, so lexing and parsing all of them take about 0.3 G instructions, 15 s. Lexing and parsing are rarely less than a twentieth of a compile; at that share a whole compile of the compiler is about 6 G instructions, 5 minutes, and the parses of imported interfaces, at most a few times as much again. The bootstrap compiles the compiler twice (stage 1 and stage 2) and links it, so it should take well under an hour: far below the four-hour limit, and work goes on. Reading files is the largest cost of this small run; `furca.link.io` reads in blobs, and a later change may read larger chunks.

## Risks / Trade-offs

- **[Behaviour of Swift that is hard to see]** Unicode details, error recovery, the order in which the checker visits nodes. → Stage oracles compare tokens, AST, diagnostics and IR before objects. Error fixtures cover every diagnostic the Swift tests check.
- **[Compiler and emulator bugs at a new scale]** About 15,000 lines of Furca, about four times the linker. → As in the linker change, fixes go into this change with tests. Each fix to the Swift compiler goes through its own tests and the linker's agreement tests.
- **[Running time]** A bootstrap of hours slows every change. → The checkpoint above, and CI runs the bootstrap only on changes to `compile/`, `link/`, `compiler/` and `emu/`.
- **[Shared modules couple compiler and linker]** → CI runs both bootstraps when `link/` changes.
- **[DWARF has no oracle]** → The golden of base §10.3, rows against the Swift IR JSON, frames against depths, and generic readers on linked files. A debugger that consumes it would be the real test, and is a later change.
- **[Base §8 is untested by any implementation]** → Gaps found while writing it are recorded in base §8 with a new draft, as the linker change did for §6.
- **[Optimized bytes have no oracle]** → Pass tests, the verifier, corpus runs and the self-check, in increasing strength.
- **[Sharing changes abort sites]** → Allowed by the spec: kinds stay, and sites still point at a pushing instruction.
- **[Two compilers to maintain]** Every change to the language now needs two implementations. → Accepted. The agreement tests make drift visible at once. Retiring the Swift compiler is a later decision.

## Migration Plan

Nothing migrates. The Swift compiler stays the default for builds and tests. `furca-compile` is an addition, used by its own tests, the bootstrap and CI. Rollback is removing `compile/` and its workflow.

## Open Questions

- **Diagnostic order under error recovery.** If porting the recovery of the parser and checker exactly turns out impractical for some paths, one option is to sort diagnostics by position (stable) in both compilers. That changes the Swift output and needs its own decision.
- **Optimizer passes beyond the five above**, such as inlining small functions or removing repeated type checks. They need measurements from the corpus runs first.
