# furca-self-hosted-compiler Specification

## Purpose

The Furca compiler written in Furca: a uFork program that compiles Furca modules and behaves as the Swift compiler does.

## Requirements

### Requirement: A compiler written in Furca
The Furca compiler SHALL be written in Furca, in `compile/`, as modules `furca.compile.*`. It SHALL run as a static image in `furca-emu`. It MAY import the library modules of the Furca linker in `link/`.

#### Scenario: Compile in the emulator
- **WHEN** `compile/furca-compile examples/hello.furca --target os` runs with the image that `compile/bootstrap.sh` installed
- **THEN** the compiler runs in `furca-emu` and writes `hello.o`

### Requirement: Command line
`compile/furca-compile` SHALL accept the arguments of `furca compile`:
- the source file;
- `--target js|rust|fpga|os`;
- `--profile debug|release`, by default `debug`;
- `--output DIR`;
- `--emit-ir`;
- `--module NAME`;
- `-I DIR` (repeatable).

It SHALL also accept:
- `--optimize` and its short form `-O`;
- the test option `--no-dwarf`, which leaves the DWARF out of debug objects.

A usage error SHALL exit with status 2. A missing target SHALL print `error: a target is required: --target js|rust|fpga|os`.

#### Scenario: Missing target
- **WHEN** `compile/furca-compile examples/hello.furca` runs without `--target`
- **THEN** it prints the missing-target message on standard error and exits with status 2

#### Scenario: Unknown option
- **WHEN** an option that neither `furca compile` nor this list defines is given
- **THEN** the wrapper exits with status 2 without running the compiler

### Requirement: Inputs and outputs
The compiler SHALL read the source file, and the objects of imported Furca modules from the `-I` directories in order, through the file-system device. The wrapper SHALL make the root of the device the deepest directory that contains the input, every `-I` directory and the output directory. Messages SHALL name the file as the user wrote it.

The compiler SHALL:
- write `<name>.o`, and with `--emit-ir` also `<name>.ir.json`, into the output directory;
- write nothing after an error.

The wrapper SHALL create the output directory when it is missing, as `furca compile` does.

#### Scenario: Relative paths outside the working directory
- **WHEN** the input is `../src/a.furca` and the output directory is `out`
- **THEN** the compiler reads the input, writes `out/a.o`, and its messages name `../src/a.furca`

#### Scenario: Missing import
- **WHEN** a module imports `examples.cell` and no `examples/cell.o` is on the search path
- **THEN** the compiler reports the missing module with the searched directories, exactly as `furca compile` does, and writes nothing

### Requirement: Same behaviour as the Swift compiler
For every source file and every set of options that both accept, the Furca compiler SHALL produce what `furca compile` produces:
- the same bytes on standard error;
- the same exit status;
- the same IR JSON with `--emit-ir`;
- the same object bytes, for release builds as they are, and for debug builds with `--no-dwarf`.

Two messages are compared only up to their colon, because the Swift compiler fills them from Foundation:
- `cannot write the output: ...`;
- the error of the object writer.

#### Scenario: Error diagnostics
- **WHEN** a module with several errors is compiled by both compilers
- **THEN** both print the same diagnostics, in the same order, each with the same line, column, source line and caret, and both exit with status 1

#### Scenario: Objects
- **WHEN** a module of the agreement corpus is compiled by both compilers for the same target and profile, debug builds with `--no-dwarf`
- **THEN** the two objects are byte-identical

#### Scenario: IR JSON
- **WHEN** both compilers compile the same module with `--emit-ir`
- **THEN** the two IR JSON files are byte-identical

### Requirement: Exit statuses
The compiler SHALL report errors by printing the rendered diagnostics on its standard output and ending with an abort whose reason is the atom `#compile_failed`. The wrapper SHALL:
- move that output to standard error;
- exit with status 1 for `#compile_failed`, dropping the emulator's abort line;
- exit with status 0 after success, printing any warnings.

Any other abort or emulator error SHALL be an internal error. The wrapper SHALL then print all output and exit with the status of `furca-emu`.

#### Scenario: Compile error
- **WHEN** the module has an error
- **THEN** standard error holds only the diagnostics, nothing is written, and the exit status is 1

#### Scenario: Internal error
- **WHEN** the compiler aborts with a reason other than `#compile_failed`
- **THEN** the wrapper prints the emulator's abort report and exits with the status of `furca-emu`

### Requirement: Reproducible output
The same source, imports and options SHALL give the same bytes on every run, with or without `--optimize`.

#### Scenario: Two runs
- **WHEN** a module is compiled twice with the same options
- **THEN** the objects, and the IR JSON files when written, are byte-identical
