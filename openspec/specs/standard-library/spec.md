# standard-library Specification

## Purpose

The standard library of Furca in `std/`: wrappers with Furca names and types for uFork's assembly library, an unchanged copy of that library, modules written in Furca, and how the library is built and tested.

## Requirements

### Requirement: Package std
The repository SHALL contain a standard library in `std/`, whose modules have package paths that begin with `std`. A program SHALL be able to use it with the compiler, the assembler, the linker and the emulator of this repository, without network access and without tools of uFork. The compiler, the linker and their bootstraps SHALL NOT depend on it.

#### Scenario: Program that uses a list
- **WHEN** a program imports `length` from `std.list`, sends `length([1, 2, 3])` to the debug device, and is compiled, linked for `os` and run
- **THEN** standard error shows the debug device's line for `3`

#### Scenario: Only what is used
- **WHEN** a program uses only `length` of `std.list`
- **THEN** its image holds the code of `length` and none of `map` or `sort`

#### Scenario: Bootstrap without the library
- **WHEN** `std/` is missing
- **THEN** `link/bootstrap.sh` and `compile/bootstrap.sh` succeed

### Requirement: Copy of uFork's assembly library
`std/ufork/` SHALL hold the assembly modules of `https://ufork.org/lib/` unchanged, as they are at one commit of uFork, with that commit and uFork's license. Every one of them SHALL be importable by its URL, also those without a wrapper. A script SHALL compare the copy with a checkout of uFork.

#### Scenario: Import by URL
- **WHEN** a program imports `{ divmod }` from `"https://ufork.org/lib/div_mod.asm"`, a module without a wrapper, and passes it to an actor as a value
- **THEN** the program links with the built library in the search directories

#### Scenario: Changed upstream
- **WHEN** the script runs against a checkout of uFork in which `lib/list.asm` differs from the copy
- **THEN** it names `list.asm` and exits with a status other than 0

### Requirement: Wrappers for the assembly library
The standard library SHALL give the exports of uFork's assembly modules Furca names and types: procedures as functions, behaviors as functions that return a `Behavior<P>`, and constants as typed constants. A user of a wrapper SHALL need no `Any` where the values have a known type. A table SHALL name, for every export of every assembly module, its wrapper or the reason why it has none, and a check SHALL compare the table with the sources.

#### Scenario: Generic procedure
- **WHEN** a module calls `reverse(xs)` of `std.list` with `xs` of type `[Fixnum]`
- **THEN** the result has the type `[Fixnum]`, and a call with a `Fixnum` is a compile error

#### Scenario: Behavior
- **WHEN** a program evaluates `create forward(target)` with `forward` of `std.actors` and sends a message to the new actor
- **THEN** `target` receives the message

#### Scenario: Requestor
- **WHEN** a handler awaits a requestor created with `timeout(slow, 100, timer)` of `std.requestor`, where `slow` needs a second
- **THEN** the `else` block of the `await` runs after about 100 milliseconds

#### Scenario: Two results
- **WHEN** a program puts 1 and 2 into an empty `Deque<Fixnum>` and pops one value
- **THEN** it gets a tuple of the deque that holds 2, and the value 1

#### Scenario: Forgotten export
- **WHEN** an assembly module in the copy exports a name that the table does not list
- **THEN** the check names the module and the export, and fails

### Requirement: Modules in Furca
The standard library SHALL have modules written in Furca for text, arithmetic, results and maps, and functions on lists that take functions, such as `map`, `filter`, `fold` and `sort`. Functions on lists SHALL work for lists of 100000 elements within the default RAM of the emulator. `sort` SHALL be stable.

#### Scenario: Functions on lists
- **WHEN** a program evaluates `fold(map([1, 2, 3], fn (n) => n * 2), 0, fn (a, n) => a + n)`
- **THEN** the result is 12

#### Scenario: Stable sort
- **WHEN** a list of pairs is sorted by its first elements, and two pairs have the same first element
- **THEN** these two keep their order

#### Scenario: Text
- **WHEN** a program splits `"a,b,,c"` at `,` and joins the parts with `;`
- **THEN** the result is `"a;b;;c"`

### Requirement: Building the library
`std/build.sh` SHALL build all modules for a target and a profile into one directory that serves as `-I` of the compiler and as `search` of the linker. The same sources SHALL give the same bytes. It SHALL build for `js`, `rust`, `fpga` and `os`; an assembly module whose numbers do not fit the words of a target SHALL be named and left out for that target.

#### Scenario: Build for os
- **WHEN** the user runs `std/build.sh --target os --profile release`
- **THEN** `std/build/os-release/` holds `std/list.o` and `https/ufork.org/lib/list.asm.o`

#### Scenario: Two builds
- **WHEN** the library is built twice, in different directories
- **THEN** all objects are byte for byte the same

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
