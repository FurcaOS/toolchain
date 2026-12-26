## ADDED Requirements

### Requirement: Fixed-point numbers
The module `std.fixed` SHALL give Furca fractional numbers: a record `Fixed` whose field `raw` is the number times 10000, so that every `Fixed` has exactly four decimal places. It SHALL be a type of its own, which the compiler does not mix with `Fixnum`. The operators `+`, `-`, `*`, `/`, `<`, `<=`, `>`, `>=`, `==`, `!=` and the unary `-` SHALL work on two values, or on one value, of this type, by the methods `plus`, `minus`, `times`, `over`, `compare`, `equals` and `negated`. It SHALL have methods for the nearest whole number and for the greatest whole number that is not larger, and functions that make a `Fixed` of a whole number and of the ratio of two whole numbers.

A product, a quotient and a ratio SHALL be the exact result rounded to four places, and a nearest whole number the exact number rounded to none; a number halfway between two SHALL be rounded away from zero. This SHALL hold whenever the result fits, also when a product on the way does not fit a fixnum of the target. A quotient or a ratio with the divisor 0 SHALL abort with the reason `#division_by_zero`. A result that does not fit SHALL wrap around, as arithmetic on fixnums does; the module SHALL state this and the range for each target.

The module SHALL build for `js`, `rust`, `fpga` and `os`. A program that uses only the arithmetic SHALL hold no code of `std.text`.

#### Scenario: Chain of operations
- **WHEN** a program evaluates `3.0 * 3.1416 + 0.5`
- **THEN** the result is 9.9248

#### Scenario: Constant
- **WHEN** a module declares `const vat = 0.19`
- **THEN** it compiles, and `100.0 * vat` is 19

#### Scenario: Mixed with a whole number
- **WHEN** a module contains `vat + 1` or `1 + vat` with `vat` of type `Fixed`
- **THEN** the compiler rejects it and names both types

#### Scenario: Whole number in a variable
- **WHEN** a program evaluates `12.99 * whole(count)` with the fixnum `count` equal to 3
- **THEN** the result is 38.97

#### Scenario: Rounding
- **WHEN** a program evaluates `ratio(1, 3)`, `ratio(2, 3)`, `ratio(-2, 3)`, `0.0001 * 0.5` and `-0.0001 * 0.5`
- **THEN** the results are 0.3333, 0.6667, -0.6667, 0.0001 and -0.0001

#### Scenario: Large factors
- **WHEN** a program for `os` multiplies `1_000_000.0` by `2_000_000.0`, whose raw values have a product above the largest fixnum
- **THEN** the result is 2000000000000, and divided by `2_000_000.0` it is 1000000 again

#### Scenario: Whole numbers
- **WHEN** a program evaluates `round()` and `floor()` of 2.5 and of -2.5
- **THEN** `round()` gives 3 and -3, and `floor()` gives 2 and -3

#### Scenario: Division by zero
- **WHEN** a handler evaluates `price / 0.0`
- **THEN** its transaction aborts with the reason `#division_by_zero`

#### Scenario: Equality and order
- **WHEN** a program evaluates `ratio(3, 3) == 1.0`, `0.5 != 0.5` and `-1.0 < 0.5`
- **THEN** the results are `true`, `false` and `true`

#### Scenario: Only the arithmetic
- **WHEN** a program that uses `+` on `Fixed` and none of the text functions is linked for `os`
- **THEN** its image has no symbol of `std.text`

### Requirement: Fixed-point numbers as text
`std.fixed` SHALL turn a `Fixed` into a text and a text into a `Fixed`. Without a number of digits, the text SHALL have as many decimal places as the number needs, and no point when it needs none. With a number of digits from 0 to 4, it SHALL have exactly that many, rounded as products are; another number of digits SHALL abort with the reason `#bad_digits`. A minus sign SHALL stand only before a text that has a digit other than 0.

Reading SHALL accept an optional minus sign, at least one digit, and optionally a point followed by at least one digit. More than four decimal places SHALL be rounded as products are. For any other text, and for a number that does not fit, the result SHALL be `undef`.

#### Scenario: Shortest text
- **WHEN** a program calls `to_text` for 12.5, 3, -0.25 and 0.0001
- **THEN** the texts are `12.5`, `3`, `-0.25` and `0.0001`

#### Scenario: Two digits
- **WHEN** a program calls `to_text` with `digits: 2` for 12.5, 2.345, -2.345 and -0.004
- **THEN** the texts are `12.50`, `2.35`, `-2.35` and `0.00`

#### Scenario: Reading
- **WHEN** a program calls `parse_fixed` with `"12.5"`, `"-0.5"`, `"7"` and `"3.14159"`
- **THEN** the results are 12.5, -0.5, 7 and 3.1416

#### Scenario: Not a number
- **WHEN** a program calls `parse_fixed` with `""`, `"-"`, `".5"`, `"1."`, `"1,5"`, `"1.2.3"` and `" 1"`
- **THEN** every result is `undef`

#### Scenario: Largest number
- **WHEN** a program for `os` calls `parse_fixed` with `"461168601842738.7903"` and with `"461168601842738.7904"`
- **THEN** the first result is the largest `Fixed`, and the second is `undef`

#### Scenario: There and back
- **WHEN** a program reads the text that `to_text(x)` gives for any `Fixed` `x`
- **THEN** the result is equal to `x`

## MODIFIED Requirements

### Requirement: Tests of the library
`std/run-tests.sh` SHALL run, in `furca-emu`, the `test` behavior of every assembly module that has one, and tests of every name that the Furca modules export. The tests SHALL call every method of the exported records by its name. A test of uFork that fails only because of the width of a fixnum SHALL be listed with the reason. The CI SHALL run the script.

#### Scenario: uFork's own tests
- **WHEN** the tests run
- **THEN** each of the 17 modules with a `test` behavior sends the verdict `true` to its judge or is on the list

#### Scenario: Missing verdict
- **WHEN** a test behavior sends no verdict before the program is idle
- **THEN** the test counts as failed, and the script exits with a status other than 0

#### Scenario: Method without a test
- **WHEN** an exported record of a module in `std/` has a method that no program in `std/tests/` calls by its name
- **THEN** the check of the names prints the module, the record and the method, and fails
