# ufork-ir-generation Specification

## Purpose

Lowering of checked modules to uFork IR, and writing it as uFork IR JSON.

## Requirements

### Requirement: Lowering to uFork IR
The compiler SHALL lower every checked module to an in-memory uFork IR module as grammar §7 maps the constructs of the core subset, with one IR definition per top-level declaration and per quad that the declaration needs.

#### Scenario: Record type
- **WHEN** a module declares `record Point(x: Fixnum, y: Fixnum)`
- **THEN** the IR defines a custom type with arity 2 and the constructor builds quads of that type

#### Scenario: Record with more than three fields
- **WHEN** a record has five fields
- **THEN** its quads hold the first two fields in X and Y, and a pair-list of the other three in Z

#### Scenario: String literal
- **WHEN** an expression contains `"hi"`
- **THEN** the IR holds the pair-list `'h','i',nil`

### Requirement: Symbolic tags and atoms
The in-memory IR SHALL keep selector tags as references to a tag block and a position, and atoms as references by name, so that the object writer can turn them into tag relocations and COMDAT groups (object format §4.3, §5.3, §5.4).

#### Scenario: Selector tag in a handler dispatch
- **WHEN** an actor has a handler `on read() -> Any` for the protocol `Cell` without `at`
- **THEN** its dispatch compares the selector against a reference to block `Cell#tags` at position 0, not against a number

#### Scenario: Protocol with at
- **WHEN** a protocol is declared `protocol Cell at -1`
- **THEN** its block is fixed at the base −1 and its first member has the tag −1

### Requirement: Generated aborts
Code that the compiler generates to abort SHALL push the reason `kind,site` of object format §8.7: the atom of the kind (`#assert`, `#pattern`, `#type_check`, `#index` or `#no_handler`) and the address of the instruction that pushes the reason.

#### Scenario: Failed pattern
- **WHEN** `let debug is Actor = caps[debug_key]` is compiled
- **THEN** the failure branch pushes a pair of `#pattern` and a reference to the pushing instruction, then executes `end abort`

### Requirement: IR JSON output
On request, the compiler SHALL write the IR of a module as uFork IR JSON (uFork `docs/ir.md`): a `{"lang": "uFork", "ast": <module>}` document with `debug` objects carrying `src`, `start` and `end` in code points. Because uFork IR cannot express tag blocks or program-wide atoms, the JSON SHALL use tags placed for the module alone, from 0 upward unless `at` fixes them, and atoms as private definitions; the output SHALL state this in a top-level `"furca"` property.

#### Scenario: Load in uFork tools
- **WHEN** the IR JSON of a module that imports only uFork assembly modules is given to uFork's JavaScript loader
- **THEN** it loads without error

#### Scenario: Debug ranges
- **WHEN** the IR JSON is written for a debug build
- **THEN** every instruction has a `debug` object whose range covers the source of the expression that produced it

#### Scenario: Deterministic output
- **WHEN** the same module is compiled twice
- **THEN** the two IR JSON files are byte for byte the same
