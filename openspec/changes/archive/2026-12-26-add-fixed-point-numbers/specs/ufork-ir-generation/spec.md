## ADDED Requirements

### Requirement: Lowering of numbers with a point
The compiler SHALL lower a number with a point to a constant of the program, a quad of the type `Fixed` of `std.fixed`, and SHALL NOT call the constructor when the program runs. The object SHALL record `std.fixed` among the modules that it imports. The object of a module without such a number SHALL be the same as before.

#### Scenario: Constant data
- **WHEN** a function contains `12.99`
- **THEN** its IR pushes a constant quad with the raw value 129900, and contains no instruction that makes a quad for it

#### Scenario: Module without such numbers
- **WHEN** a module without a number with a point and without an import of `std.fixed` is compiled
- **THEN** its object does not name `std.fixed`
