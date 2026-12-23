# compiler-bootstrap Specification

## Purpose

Building the Furca compiler from an earlier image of itself: the committed stage-0 compiler, the fixed point of the compiler compiling itself, and the agreement with stage 0 and with committed expectations on a corpus.

## Requirements

### Requirement: Stage 0
The repository SHALL contain an image of the Furca compiler, `seed/furca-compile.elf.gz`, a release build made by `compile/bootstrap.sh`. `seed/furca compile` SHALL run it in `furca-emu` with the options of `compile/furca-compile` and without DWARF. It SHALL compile the modules of the Furca compiler, and the modules of `link/` that it imports. The Furca linker SHALL link them into the stage-1 image. `seed/update.sh` SHALL replace the image by the one that the bootstrap installed.

#### Scenario: Build stage 1
- **WHEN** `compile/bootstrap.sh` runs with a built linker and release `furca-emu`
- **THEN** it compiles the modules with `seed/furca compile`, links them with `link/furca-link`, and writes stage 1

#### Scenario: No other compiler
- **WHEN** the repository is cloned and only `furca-emu` is built
- **THEN** `link/bootstrap.sh` and then `compile/bootstrap.sh` build the linker and the compiler

### Requirement: Fixed point
Stage 1 SHALL compile the same modules with the same options, debug builds with `--no-dwarf`. When its objects differ from those of stage 0, because the compiler's sources write other objects than stage 0, the script SHALL name the first difference, link stage 1 again from the objects that stage 1 wrote, and compile the modules again with it. Those objects SHALL be byte-identical to the ones it was linked from; otherwise the script SHALL print the first module, offset and section that differ, and fail.

Stage 1 SHALL then compile the modules again with DWARF. The Furca linker SHALL link them into stage 2, which the script installs as `compile/build/furca-compile.elf` after `llvm-dwarfdump --verify` has read it.

#### Scenario: Objects agree
- **WHEN** the bootstrap runs and the compiler writes what stage 0 writes
- **THEN** every object that stage 1 writes equals the object that stage 0 wrote, and the script reports the fixed point

#### Scenario: Changed output
- **WHEN** a change to the compiler alters the objects that it writes
- **THEN** the script reports the difference from stage 0, compiles the modules a second time with the compiler's own objects, and reports the fixed point

#### Scenario: No fixed point
- **WHEN** the objects of the second time differ from those that stage 1 was linked from
- **THEN** the script names the module, the offset and the section, and exits with a failure status

### Requirement: Agreement on a corpus
The repository SHALL contain expected results for the sources that seldom change:
- in `compile/tests/golden`, for each of them: tokens, AST dump, rendered diagnostics and IR dump;
- for each error file: the expected standard error and exit status.

These sources SHALL include:
- the examples of the specifications, `compile/tests/spec`;
- `link/ufork/dev.furca` and `link/tests/examples`;
- one error file for each diagnostic of `compile/tests/errors`.

`compile/run-tests.sh` SHALL compare the Furca compiler's output, stage by stage, with these results, and its objects and IR JSON with those that stage 0 writes, for `os`, `js`, `rust` and `fpga` in both profiles. With `--slow` it SHALL also compare the compiler with stage 0 on the whole corpus, which adds the modules of `link/` and `compile/`.

With `FURCA_UPDATE_GOLDEN=1` the stage tests SHALL write the token, AST, IR and `os` diagnostic dumps instead of comparing them.

#### Scenario: Error fixture
- **WHEN** an error file of the corpus is compiled by the Furca compiler
- **THEN** its standard error equals the committed expectation, and the exit status is 1

#### Scenario: Unintended change
- **WHEN** a change to the compiler alters the object of a corpus module
- **THEN** the comparison with stage 0 fails and names the module

### Requirement: Optimizer self-check
With `--optimize-check`, the bootstrap SHALL also:
1. compile the compiler with stage 1 and `--optimize`;
2. link the result;
3. compile the agreement corpus with that image.

Every output SHALL equal the output of stage 1.

#### Scenario: Optimized compiler agrees
- **WHEN** `compile/bootstrap.sh --optimize-check` runs
- **THEN** the optimized stage compiles every corpus module to the bytes that stage 1 gives

### Requirement: Shared modules keep the linker's fixed point
A change to a module of `link/` that the compiler imports SHALL keep `link/bootstrap.sh` at its fixed point and `link/run-tests.sh` passing.

#### Scenario: Shared module changed
- **WHEN** a function is added to `furca.link.bytes` for the compiler
- **THEN** both bootstraps reach their fixed points
