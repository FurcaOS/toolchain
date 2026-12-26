## ADDED Requirements

### Requirement: Generated programs
The repository SHALL contain a generator that writes random valid Furca programs together with the output that each must give. The same seed SHALL give the same program. The generator SHALL compute the output by the rules of the grammar, without the Furca compiler or the emulator.

#### Scenario: Repeatable
- **WHEN** the generator runs twice with the seed 7
- **THEN** both runs write the same program and the same expected output

#### Scenario: Error in all builds
- **WHEN** the compiler gives a wrong result for a construct in every profile, with and without `--optimize`
- **THEN** the test fails, because the output differs from the computed one

#### Scenario: Aborted transaction
- **WHEN** a generated handler sends a message and then divides by zero
- **THEN** the expected output lacks the message

### Requirement: Differential testing
The tests SHALL compile and link each generated program with both profiles, each with and without `--optimize`, and SHALL run each image with and without the JIT compiler. Every run SHALL give the expected output. For a sample of the programs, the tests SHALL also compile for `js`, `rust` and `fpga`, and SHALL compile twice and compare the objects.

#### Scenario: Error of the optimizer
- **WHEN** the optimizer changes what a program prints
- **THEN** the test names the seed, the variants that differ and the first different line

### Requirement: Invalid input
The tests SHALL give the compiler changed sources, random bytes, and modules that import damaged objects. For each, the compiler SHALL end within a limit of instructions and memory that depends only on the size of the input, either with status 0 and an object, or with status 1, a diagnostic and no file. It SHALL write only into the output directory.

#### Scenario: Internal error
- **WHEN** the compiler ends with an abort other than `#compile_failed`
- **THEN** the test reports a finding with the seed and the input

#### Scenario: Endless compile
- **WHEN** the compiler does not end within the limit
- **THEN** the test stops it and reports a finding, on a fast and on a slow machine alike

#### Scenario: Damaged interface
- **WHEN** a module imports an object whose interface section has changed bytes
- **THEN** the compiler reports the import as an error or compiles the module, and does not end with an internal error

### Requirement: Defenses of compiled programs
The tests SHALL attack compiled programs with forged messages, values and indexes. In every variant of the differential tests, an attack SHALL end in an aborted transaction without any effect that another actor or a device can see.

#### Scenario: Wrong argument
- **WHEN** an assembly module sends a handler that takes a `[Fixnum]` a list whose last element is an atom
- **THEN** the transaction aborts, the state of the actor is unchanged, and the body of the handler did not run

#### Scenario: Number as a capability
- **WHEN** a message gives a fixnum for a parameter whose type is a protocol
- **THEN** the transaction aborts, and nothing is sent

#### Scenario: Check kept by the optimizer
- **WHEN** a module is compiled with `--optimize`
- **THEN** it stops the same attacks as without

#### Scenario: Device that was not requested
- **WHEN** a program looks up a device in its boot message that its devices note does not list
- **THEN** it gets `undef`

### Requirement: Findings
A failed test SHALL print the seed and a command that repeats it, and SHALL offer a smaller input that still fails. Each error found SHALL be fixed and have a regression case, which every later run checks.

#### Scenario: Smaller program
- **WHEN** a generated program of 200 statements fails because of one of them
- **THEN** the script leaves out statements as long as the failure stays, and writes the smaller program

### Requirement: Short run in the workflow
`compile/fuzz/fuzz.sh --quick` SHALL check the regression cases, the attacks and a fixed list of seeds. The compiler workflow SHALL run it when the compiler or what it is built from changed.

#### Scenario: Same commit twice
- **WHEN** the short run tests the same commit twice
- **THEN** it uses the same inputs and gives the same result
