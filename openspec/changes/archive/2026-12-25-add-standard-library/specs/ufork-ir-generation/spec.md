## ADDED Requirements

### Requirement: Procedures from other languages
A name that an import item takes from a module given by a source string, with a function type, SHALL be treated as the address of code. A call SHALL push the arguments from left to right and the return address, and enter that code directly; the result is what the code leaves in their place. When such a name is used as a value, the compiler SHALL make a function value that passes its arguments on to the code. Function values that a Furca module exports SHALL be called as before.

#### Scenario: Call of an assembly procedure
- **WHEN** a module imports `{ len: fn([Any]) -> Fixnum }` from `"https://ufork.org/lib/list.asm"` and evaluates `len([7, 8, 9]) + 1`
- **THEN** the program computes 4, and the IR has no `part` between the arguments and the entry of `len`

#### Scenario: Several arguments
- **WHEN** `nth: fn([Any], Fixnum) -> Any` from the same module is called as `nth([7, 8, 9], 2)`
- **THEN** the result is 8

#### Scenario: Procedure as a value
- **WHEN** `len` is passed to a parameter `f: fn([Any]) -> Fixnum`, and `f([7, 8])` is evaluated there
- **THEN** the result is 2

#### Scenario: Constant alias
- **WHEN** a module declares `export const size = len`, and another module calls `size([7, 8])`
- **THEN** the result is 2

### Requirement: Function values of imported functions
Each function that a module imports and uses as a value SHALL have a function value of its own, also when it imports functions with the same original name from several modules.

#### Scenario: Two functions with the same name
- **WHEN** a module imports `compare as a` from `std.text` and `compare as b` from `std.math`, and passes both as values
- **THEN** each value calls its own function
