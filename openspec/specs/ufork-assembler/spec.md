# ufork-assembler Specification

## Purpose

`compile/furca-assemble`, an assembler written in Furca that turns modules in uFork's assembly language into objects that the Furca linker links.

## Requirements

### Requirement: Assemble command
`compile/furca-assemble FILE --module URL --target js|rust|fpga|os [--profile debug|release] [--output DIR]` SHALL assemble one uFork assembly module into an object. The assembler SHALL be a Furca program that runs in `furca-emu`. The object of `https://ufork.org/lib/list.asm` SHALL be written to `https/ufork.org/lib/list.asm.o` in the output directory. The exit statuses SHALL be those of `compile/furca-compile`.

#### Scenario: Successful run
- **WHEN** the user runs `compile/furca-assemble list.asm --module https://ufork.org/lib/list.asm --target os --output out`
- **THEN** the tool writes `out/https/ufork.org/lib/list.asm.o` and exits with status 0

#### Scenario: Module name that leaves the directory
- **WHEN** the module is `https://ufork.org/../../x.asm`
- **THEN** the tool reports the name and writes nothing

### Requirement: Assembly language
The assembler SHALL accept the language that uFork's `docs/asm.md` defines: imports, labels, statements with their optional last operand, all instructions and data statements, literals, fixnums with a radix, characters, types, names and quoted names, comments and exports. It SHALL give the same quads as uFork's assembler, with the same operands and continuations.

#### Scenario: uFork's library
- **WHEN** each of the 31 modules in `std/ufork/` is assembled
- **THEN** its quads are those of the stored reference text, which uFork's assembler made from the same source

#### Scenario: Implicit continuation
- **WHEN** a statement without its last operand is followed by a label and `ref std.commit`
- **THEN** the instruction continues at the import `std.commit`

#### Scenario: Pseudo-instructions
- **WHEN** a module contains `call proc`, `return` and `if_not f`
- **THEN** they become a `push` of the return address that continues at `proc`, a `jump`, and an `if` with its branches exchanged

### Requirement: Objects of assembly modules
The object SHALL follow object format §5.8: a section for each definition, global symbols for the exports, absolute for fixnums and literals, aliases for exports of imported names, no tag blocks, no atoms, and an empty interface. Relative imports SHALL be resolved against the URL of the module. The module note SHALL give the language `asm`. The object SHALL have no debug information.

#### Scenario: Relative import
- **WHEN** `https://ufork.org/lib/rq/race.asm` imports `"../std.asm"` and refers to `std.commit`
- **THEN** the object refers to the undefined symbol `https://ufork.org/lib/std.asm::commit`

#### Scenario: Constant
- **WHEN** a module exports the label `timer_key` of the statement `ref 2`
- **THEN** the object has an absolute global symbol with the fixnum 2

#### Scenario: Export of an import
- **WHEN** `lib.asm` exports `sink_beh`, whose statement is `ref std.sink_beh`
- **THEN** the object records an alias to `https://ufork.org/lib/std.asm::sink_beh`

### Requirement: Errors in assembly source
The assembler SHALL report errors as the compiler does, with file, line, column and the source line, and SHALL then write no object. It SHALL report at least: unknown operators, a wrong number or kind of operands, undeclared, duplicate and circular labels, an import name that is not declared, an export without a definition, a module without exports, a last statement that continues nowhere, and a fixnum that does not fit the target.

#### Scenario: Undeclared label
- **WHEN** line 7 of a module is `    push foo` and nothing defines `foo`
- **THEN** the tool reports `FILE:7:10: error: undeclared name 'foo'` and exits with status 1

#### Scenario: Number too large for the target
- **WHEN** a module with the number 40000 is assembled for `fpga`
- **THEN** the tool reports the number and the target
