## ADDED Requirements

### Requirement: Numbers with a point
A number with a point SHALL be a value of the type `Fixed` of the module `std.fixed`, equal to `Fixed(raw: n)` where `n` is the number times 10000. A `-` directly before the number SHALL belong to its value. The module that contains the number SHALL NOT need to import `Fixed` for this, and a declaration of its own with the name `Fixed` SHALL NOT change the meaning of the number. To write the name of the type, a module SHALL import it as any other.

Such a number SHALL be allowed wherever a literal is: in expressions, as or within the value of a constant, as a default value, and as a pattern. As a pattern, it SHALL match the `Fixed` with the same value.

The compiler SHALL find `std.fixed` on the import search path, as the imports of a module, and SHALL report at the first number with a point when it is not there. In the module `std.fixed` itself, a number with a point SHALL be an error. A number whose `n` does not fit a fixnum of the target SHALL be an error (grammar §6 rule 10).

The compiler SHALL NOT convert a `Fixnum` to a `Fixed`, neither a literal nor another value.

#### Scenario: Type of a number
- **WHEN** a module without imports contains `fn price() = 12.99`
- **THEN** it compiles, `price()` has the type `Fixed`, and its `raw` is 129900

#### Scenario: Constants
- **WHEN** a module exports `const vat = 0.19` and `const rates = [0.07, -0.5]`, and another module imports them
- **THEN** both compile, and the values are those of `Fixed(raw: 1900)`, `Fixed(raw: 700)` and `Fixed(raw: -5000)`

#### Scenario: Patterns
- **WHEN** a function evaluates `match x { 12.99 => 1, -0.5 => 2, _ => 3 }` for 12.99, -0.5 and 1.0
- **THEN** the results are 1, 2 and 3

#### Scenario: Whole number instead
- **WHEN** a module contains `let total: Fixed = 5` or `price * 3` with `price` of type `Fixed`
- **THEN** the compiler reports that a `Fixnum` cannot be used where `Fixed` is expected

#### Scenario: Own type with this name
- **WHEN** a module declares `record Fixed(a: Fixnum)` and contains `12.99`
- **THEN** the number has the type of `std.fixed`, not that of the module

#### Scenario: Number too large for the target
- **WHEN** a module that contains `12.99` is compiled for `fpga`
- **THEN** the compiler reports that the number does not fit the target

#### Scenario: Module not found
- **WHEN** a module contains `12.99` and no directory of the import search path holds `std.fixed`
- **THEN** the compiler reports at the number that the module `std.fixed` was not found

#### Scenario: Exported function without a return type
- **WHEN** a module exports `fn price() = 12.99`, does not import `Fixed`, and another module calls `price()`
- **THEN** the compiler tells the other module, as for every type that an exporting module does not name, to declare the return type there
