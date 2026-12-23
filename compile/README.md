# The Furca compiler in Furca

This directory holds a second Furca compiler, written in Furca. It is a port of the Swift compiler in `compiler/` (`furca compile`), stage by stage: the same lexer, parser, semantic analysis, lowering, IR JSON and object writer. Given the same source, imports and options, it prints the same diagnostics, exits with the same status, and writes the same objects and IR JSON, byte for byte. The Swift compiler is stage 0 and the oracle for its tests.

The compiler is a uFork program. It runs in `furca-emu`, reads its request on standard input, and reads and writes files through the file-system device. A wrapper, `furca-compile`, gives it the command line of `furca compile`.

Beyond the Swift compiler it has an IR optimizer, `--optimize`, and it writes DWARF into debug objects, as the [object format](../docs/dev/object-format.md) §8 specifies.

## Building

You need the Swift compiler (`compiler/`, `swift build`), the release build of `furca-emu` (`emu/`, `cmake --preset release && cmake --build --preset release`) and the Furca linker image (`link/bootstrap.sh`). The bootstrap and the tests also read the DWARF with `llvm-dwarfdump` and `llvm-readelf`, which they look for on `PATH`, in Homebrew's `llvm` and in `/usr/lib/llvm-*`; `LLVM_BIN` names another directory.

```sh
compile/bootstrap.sh                   # debug build; --release for a release build
compile/bootstrap.sh --optimize-check  # and check the optimizer on the compiler itself
```

`bootstrap.sh` builds the compiler and checks it against stage 0:

1. Stage 0 compiles the compiler's modules, and the modules of `link/` that it imports, into objects A.
2. The Furca linker links them into stage 1.
3. Stage 1, running in `furca-emu`, compiles the same modules with the same options into objects B; debug objects with `--no-dwarf`.
4. Every object of B must equal its object of A, byte for byte. When one differs, the script prints the module, the first offset that differs and the section it falls in.
5. Stage 1 compiles the modules again with DWARF, and the Furca linker links them into stage 2. LLVM's tools must read it. Then it becomes `build/furca-compile.elf`, the image that `furca-compile` runs by default.

Modules whose imports are compiled compile at the same time, at most `$JOBS` at once, by default one per processor but no more than 6, because a large module takes up to 2 GiB.

With `--optimize-check`, stage 1 then compiles the modules with `--optimize`, the Furca linker links them into `stage1-opt`, and `stage1-opt` must compile the whole corpus as stage 0 does (`tests/matrix.sh`). A miscompiling optimizer would almost certainly break this.

## Running

```sh
compile/furca-compile FILE --target js|rust|fpga|os [--profile debug|release]
    [--output DIR] [--emit-ir] [--module NAME] [-I DIR]... [--optimize|-O]
    [--no-dwarf] [--compiler IMAGE]
```

The options are those of `furca compile`, and three more:

| Option | Meaning |
|---|---|
| `--optimize`, `-O` | optimize the IR before writing the object and the IR JSON (below) |
| `--no-dwarf` | leave the DWARF out of debug objects, so that they equal those of `furca compile`; for tests |
| `--compiler IMAGE` | the compiler image, by default `$FURCA_COMPILER` or `build/furca-compile.elf` |

The exit status tells what happened:

| Status | Meaning |
|---|---|
| 0 | The compiler wrote its outputs; warnings went to standard error. |
| 1 | The module has errors, which went to standard error, and nothing was written. |
| 2 | The command line is wrong. |
| other | An internal error: the status of `furca-emu`, after what it and the compiler printed. |

The wrapper makes the root of the file-system device the deepest directory that holds the input, every `-I` directory and the output directory, and it creates the output directory, as `furca compile` does. Paths with spaces or `#` are refused, because the request is made of words. Messages name the files as you wrote them.

`FURCA_EMU` names the emulator. `FURCA_COMPILE_OPTIONS` adds `furca-emu` options, for example `--stats`. `FURCA_COMPILE_QUOTA` replaces the quotas, `MEM,EVENTS,CYCLES`, and `FURCA_COMPILE_RAM_MAX` the RAM limit, 64 M quads by default: with a smaller limit, the emulator spends most of its time collecting garbage on modules with large tables.

Two messages differ from those of `furca compile` after their colon, because the Swift compiler prints a Foundation error there: `error: cannot write the output: ...` and the reason in `cannot import 'M' from 'P': ...` when a file cannot be read.

## The request

The wrapper writes the request on the compiler's standard input: UTF-8 text with one directive per line, `#` starting a comment.

| Directive | Meaning |
|---|---|
| `file NAME` | the source file as the user wrote it, for messages |
| `path PATH` | the same file, relative to the root of the file-system device |
| `target T` | `js`, `rust`, `fpga` or `os` |
| `profile P` | `debug` or `release`; `debug` by default |
| `module NAME` | the module name; from `file` when not given |
| `search NAME PATH` | repeatable: an `-I` directory as the user wrote it, and relative to the root |
| `output PATH` | the output directory, relative to the root; `.` by default |
| `emit-ir` | also write `<name>.ir.json` |
| `optimize` | optimize the IR |
| `dwarf off` | no DWARF in debug objects |
| `end` | the end of the request |

The compiler prints its diagnostics on standard output, which the wrapper copies to standard error. After an error it aborts with `#compile_failed`, which the wrapper turns into exit status 1; a request it cannot read aborts with `#bad_request`, and an internal error, such as optimized IR that the verifier rejects, with `#internal_error`.

## The optimizer

`--optimize` works on the IR after lowering. It applies five passes in this order, in rounds until none changes anything, at most 16:

1. **Jump threading.** A link to `push` of a constant followed by `if` goes to the branch that the constant takes; a link to `push` of known code followed by `jump` goes to that code.
2. **Constant folding.** `push a, push b` followed by `alu add`, `sub`, `mul`, `and`, `or` or `xor`, or by `cmp`, and `push a, alu not`, become one `push` when the result is exact and fits the target's fixnums. Divisions, shifts and rotations are never folded.
3. **Stack peepholes.** `push x, drop 1` and `dup 1, drop 1` vanish; `drop m, drop n` becomes `drop m+n` while that stays within the reach of `drop`; `pick 1` becomes `dup 1`; `roll 1` and `roll -1` vanish.
4. **Sharing.** Equal instructions with equal successors merge, from the last instruction to the first. Two generated aborts of the same kind merge, and their site names the one that remains. In a debug build only instructions with equal source ranges merge, so the IR JSON keeps exact ranges.
5. **Dead instructions.** Instructions that no definition reaches are removed, and the others numbered again in order.

After each round a verifier checks that every link resolves, that the stack depths agree along every edge, and that no instruction without a continuation has gained one. A failure is an internal error, and nothing is written. The result depends only on the input and the profile.

## The DWARF

A debug object describes its source for a debugger: the line, column and length of the source of each instruction, the functions, actors, types and protocols, where each parameter, variable, field and captured value is at each instruction, the frames, the places where the compiler made an abort, and the source text itself. [Object format](../docs/dev/object-format.md) §8 has the details.

The DWARF only adds sections: without them, the object is the one that `--no-dwarf` and `furca compile` write. Release objects have none. The Furca linker puts it into debug images and shared objects, so `llvm-dwarfdump --all IMAGE` shows it.

## Tests

```sh
compile/run-tests.sh [--slow] [NAME...]
```

`tests/tests.txt` lists the steps, and the comment at the top of `run-tests.sh` explains them; `--slow` adds those of `tests/slow.txt`. First the script has the Swift compiler write its fixtures into `build/` (`FurcaCompileFixtureTests` with `FURCA_WRITE_COMPILE_FIXTURES=1`), unless `FURCA_COMPILE_FIXTURES=keep`.

The fixtures cover the corpus of `tests/corpus.txt` (the modules of `link/` and `compile/`, the examples of `link/tests`, and `compiler/Tests/Fixtures`) and the error cases of `tests/errors`, one for each failing text that the Swift compiler's tests check. The error cases and their expected output are committed; the other fixtures are build products.

The tests compare the Furca compiler with stage 0 stage by stage:

- **Stages** (`tests/lib/*_test.furca`): the source decoder and the renderer, tokens, syntax trees, interfaces, and, with `--slow`, diagnostics, IR dumps, IR JSON and objects.
- **The wrapper** (`tests/check/`): its command line, outputs, an unreadable input, a file that cannot be written, an object that cannot be read, and an internal error.
- **The optimizer** (`tests/lib/opt_test.furca`): each pass on small IR inputs.
- **The DWARF**: the dump of `examples.hello` against the one reviewed for object format §10.3, and, with `--slow`, for the debug object of every corpus module: that the DWARF only adds, that each instruction has the row of its source range, and that the frames follow the stack depths (`tests/lib/debug_test.furca`).
- **The DWARF in linked files** (`tests/dwarf_link.sh`): images, a library and a program that uses it, linked by the Furca linker with and without DWARF. LLVM's tools must read them (`tests/verify_dwarf.sh`), complaining only about the vendor operation `DW_OP_UFORK_nth`, and they must run as without DWARF.
- **The Unicode tool** (`tests/tools/`): the module that `tools/unicode.furca` prints for small data files.
- **The matrix** (`tests/matrix.sh`, with `--slow`): every corpus module for its targets in both profiles through `furca-compile` and `furca compile`, comparing standard error, exit status, objects and IR JSON, and every error case against its expected output.
- **Optimized runs** (`tests/opt_runs.sh`, with `--slow`): the examples of `link/tests` compiled with and without `--optimize` must run alike, and two optimized compiles must give the same objects. It prints a table of the instructions that each run took.

The steps that read the whole corpus split it over `$SHARDS` processes, by default half the processors, at most 6.

## Unicode properties

`furca/compile/unicode.furca` is generated: how many terminal cells a character takes, and which characters are `Alphabetic`. `tools/unicode.sh` writes it with the Furca program `tools/unicode.furca`, which the Furca compiler and linker build, from the data files of the Unicode Character Database. The script downloads them into `build/ucd/` when they are not there.

The Swift compiler takes the same properties from its standard library, and the two must agree. When a new Swift toolchain brings a new version of Unicode, run the script with `UNICODE_VERSION` set to it, and change its default. `tools/unicode-apple.txt` lists the private-use characters that Swift on macOS calls `Alphabetic` beyond Unicode.

## Sources

| Path | Content |
|---|---|
| `furca/compile/` | the modules `furca.compile.*`, listed in the design of the OpenSpec change `add-self-hosted-compiler` |
| `furca-compile`, `bootstrap.sh`, `run-tests.sh` | the scripts |
| `tools/` | the generator of `furca/compile/unicode.furca` |
| `tests/` | test programs, wrapper checks, the corpus list, the error cases and expected outputs |
