## Why

Furca has whole numbers only. A program that needs a price, an average or a measured value has to scale numbers by hand, and then a wrong factor, a product that is too large for a fixnum, or a division by zero gives a wrong result without a message. A type in the standard library can do this once, correctly, for every target, and the language can let people write its values as they know them: `12.99`.

## What Changes

- Add the module `std.fixed` with the record `Fixed`, a decimal number with four places after the point:
  - the operators `+ - * /`, `< <= > >=`, `== !=` and unary `-`, through the methods that the change `add-operator-overloading` defines, and the methods `round` and `floor`;
  - functions that make numbers of whole numbers: `whole(count)` and `ratio(1, 3)`;
  - conversion from and to text: `parse_fixed("12.5")` and `to_text(price, digits: 2)`.
- Add numbers with a point to the language. `12.99`, `3.1415` and `-0.5` are values of type `Fixed`: the compiler makes the record itself, without a constructor and without an import. They also work in constants and in patterns.
- More than four places in such a number, and a number that does not fit the target, are compile errors.
- `Fixed` is a type of its own. A whole number is never converted: `price * 3` is a compile error, `price * 3.0` and `price * whole(count)` work.
- Products and quotients are rounded to the nearest number, and are exact when the result fits, even if a product on the way does not fit a fixnum.
- `/` aborts with `#division_by_zero`, where `/` on fixnums gives `undef`.
- `std/check-names.sh` also checks that the tests use every method of the records that the library exports.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `furca-parsing`: numbers with a point as tokens.
- `furca-semantic-analysis`: their type and their limits.
- `ufork-ir-generation`: their lowering.
- `standard-library`: fixed-point numbers, their text form, and tests of methods.
- `vscode-extension`: numbers with a point in the editor.

## Non-goals

- Converting whole numbers to `Fixed` without being asked.
- Floating-point numbers, exponents such as `1.5e3`, and forms such as `.5` and `1.`.
- Roots, powers, logarithms, trigonometric functions and `%`.
- A number of places that the user chooses. `Fixed` always has four.
- Detecting overflow of sums: they wrap around, as in `std.math`.
- The chapters of The Furca Book; the change `add-furca-book` gets a note.

## Impact

- Depends on `add-operator-overloading`, which comes first.
- New: `std/fixed.furca` and its tests.
- Changed: lexer, parser, checks and lowering in `compile/furca/compile/`, `docs/dev/grammar.md`, `editors/vscode/`, `std/README.md`, `std/check-names.sh`.
- A module that uses such a number needs `std.fixed` on its import search path.
- The range depends on the target: about ±461 trillion on `os`, ±107,374 on `js` and `rust`, and only ±1.6 on `fpga`.
