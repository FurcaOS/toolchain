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
`std/run-tests.sh` SHALL run, in `furca-emu`, the `test` behavior of every assembly module that has one, and tests of every name that the Furca modules export. A test of uFork that fails only because of the width of a fixnum SHALL be listed with the reason. The CI SHALL run the script.

#### Scenario: uFork's own tests
- **WHEN** the tests run
- **THEN** each of the 17 modules with a `test` behavior sends the verdict `true` to its judge or is on the list

#### Scenario: Missing verdict
- **WHEN** a test behavior sends no verdict before the program is idle
- **THEN** the test counts as failed, and the script exits with a status other than 0
