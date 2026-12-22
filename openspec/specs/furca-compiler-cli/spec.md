# furca-compiler-cli Specification

## Purpose

The `furca` command: inputs, options for target and profile, output files, import search, diagnostics and exit status.

## Requirements

### Requirement: Compile command
The `furca` tool SHALL provide `furca compile <file.furca>`, which compiles one module and writes its object, `<name>.o`, into the output directory.

#### Scenario: Successful compile
- **WHEN** the user runs `furca compile examples/hello.furca --target os`
- **THEN** the tool writes `hello.o` and exits with status 0

#### Scenario: Compile error
- **WHEN** the module has an error
- **THEN** the tool writes no files and exits with status 1

### Requirement: Options
The compile command SHALL accept `--target js|rust|fpga|os`, which chooses the word format, `--profile debug|release` with the default `debug`, `--output <dir>`, `--emit-ir` to also write `<name>.ir.json`, `--module <name>` to give the module name, and `-I <dir>` to add a directory to the import search path.

#### Scenario: IR on request
- **WHEN** the user passes `--emit-ir`
- **THEN** the tool writes both `<name>.o` and `<name>.ir.json`

#### Scenario: Missing target
- **WHEN** the user omits `--target`
- **THEN** the tool reports that a target is required and exits with status 2

### Requirement: Import search
The compiler SHALL find the object of an imported package path `a.b.c` as `a/b/c.o` in the directories of `-I`, in order, and SHALL report an imported Furca module whose object is missing.

#### Scenario: Missing import
- **WHEN** a module imports `examples.cell` and no `examples/cell.o` is on the search path
- **THEN** the tool reports the missing module with the searched directories

### Requirement: Diagnostics
The tool SHALL print diagnostics as `<file>:<line>:<column>: error|warning: <message>`, with lines and columns counted from 1 and columns in code points, followed by the source line and a caret.

#### Scenario: Error format
- **WHEN** an undeclared name `cout` is used at line 3, column 9
- **THEN** standard error shows `hello.furca:3:9: error: undeclared name 'cout'`, the line, and a caret under `cout`

### Requirement: Link command
The `furca` tool SHALL provide `furca link`, the stage-0 linker. It SHALL read a link request in the format of the Furca linker from the file given as its argument, or from standard input for `-`, and write the image that the request names. It SHALL exit with status 0 on success, 1 for a link error, and 2 for a request it cannot handle.

#### Scenario: Link an image
- **WHEN** the user runs `furca link request.txt` with a request for a static `os` image
- **THEN** the tool writes the image and exits with status 0

#### Scenario: Undefined symbol
- **WHEN** a symbol is undefined
- **THEN** the tool reports it, writes nothing, and exits with status 1
