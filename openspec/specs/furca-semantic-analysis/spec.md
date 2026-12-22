# furca-semantic-analysis Specification

## Purpose

Name resolution, the rules outside the grammar (grammar §6) and type checking, for the core subset.

## Requirements

### Requirement: Core subset
The compiler SHALL check and compile modules made of these constructs: imports and exports, constants, type aliases, functions and lambdas, records, enums, protocols with handler and method members but without events, actors with state parameters, `var` fields, pattern handlers and selector handlers, the statements `let`, `var`, assignment, `return`, `if`, `match`, `while`, `for`, `break`, `continue`, `send`, `become`, `abort` and `assert`, `await` of services, selector handlers and requestors, with and without `else`, the `create` operator, and `boot` and `test`. A module that uses any other construct, such as an actor that conforms to `Requestor` or `Service`, SHALL be rejected with an error naming the construct and stating that it is not supported yet.

#### Scenario: Unsupported construct
- **WHEN** a module declares an actor with an event handler `on timer.tick(n: Fixnum)`
- **THEN** the compiler reports that event handlers are not supported yet, at the position of the handler

#### Scenario: Supported program
- **WHEN** the module of object format §10.1 is compiled
- **THEN** semantic analysis reports no diagnostic

#### Scenario: Program that awaits
- **WHEN** the program of grammar §8.3, which awaits the clock and `fib(20)`, is compiled
- **THEN** semantic analysis reports no diagnostic

### Requirement: Name resolution
The compiler SHALL resolve every name to a declaration in its scope, an imported module, or the standard prelude, and SHALL enforce that a name is declared once per scope (grammar §6 rule 9) and that names have the right case (grammar §6 rule 1).

#### Scenario: Undeclared name
- **WHEN** a function refers to `count` that no enclosing scope declares
- **THEN** the compiler reports an undeclared name at its position

#### Scenario: Wrong case
- **WHEN** a module declares `record point(x: Fixnum)`
- **THEN** the compiler reports that a record name must be an `UpperId`

### Requirement: Rules outside the grammar
For the core subset, the compiler SHALL enforce grammar §6 rules 1 to 11, 15 to 17, 19 to 22 and 25 to 27.

#### Scenario: Effect in a pure function
- **WHEN** a top-level function contains `send x to a`
- **THEN** the compiler reports that effects are allowed only in actors, `boot` and `test`

#### Scenario: Literal out of range
- **WHEN** a module compiled for a 16-bit target contains the literal `20000`
- **THEN** the compiler reports that the literal does not fit a 15-bit fixnum

#### Scenario: Non-exhaustive match
- **WHEN** a `match` over an enum with cases `A` and `B` has an arm for `A` only
- **THEN** the compiler reports that the case `B` is not covered

#### Scenario: Field assigned after an await
- **WHEN** a handler assigns a `var` field in a statement after an `await`, or anywhere in a loop that awaits
- **THEN** the compiler reports that fields are read-only copies after an `await` (rule 4)

### Requirement: Type checking
The compiler SHALL check types as grammar §4.10 defines them for the core subset: nominal subtyping through declared conformances, the variance rules, optionals and their narrowing, generic functions with protocol bounds, and the rule that a value of type `Any` is used only where `Any` is expected.

#### Scenario: Missing conformance
- **WHEN** a module declares `protocol Shape`, a function `fn f<T: Shape>(x: T)`, and calls `f` with a record that does not declare `Shape`
- **THEN** the compiler reports that the record does not conform to `Shape`

#### Scenario: Use of Any
- **WHEN** a value of type `Any` is passed where a `Fixnum` is expected
- **THEN** the compiler reports that the value must be narrowed with `is` first

### Requirement: Interfaces of imported modules
The compiler SHALL type-check names imported from Furca modules against the interfaces in the `.furca.interface` sections of their objects, and SHALL accept names imported from modules in other uFork languages with the type that the import item gives, or `Any` without one.

#### Scenario: Import from a compiled module
- **WHEN** module `b` imports `a` and the object of `a` is on the import search path
- **THEN** `b` compiles without the source of `a`, and its imports section records the interface hash of `a`

#### Scenario: Import from assembly
- **WHEN** a module imports `{ debug_key: Fixnum }` from `"https://ufork.org/lib/dev.asm"`
- **THEN** `debug_key` has the type `Fixnum`, and the object records the type for the linker

### Requirement: Typing of await
The compiler SHALL type an `await` as grammar §4.7 says. It SHALL accept it only in a handler, `boot` or `test`, outside function values. The static type of the callee SHALL decide the request: a `Requestor<I, O>` gets `I` and replies `O`, a `Service<A, R>` gets `A` and replies `R`, a selector handler with `-> T` replies `T`, and any other actor is awaited like a service and replies `Any`. The arguments SHALL form the input: `undef` without arguments, the one argument, or their tuple. An `else` SHALL be accepted only for a requestor, and its block SHALL end with `return` or `abort` (rule 11).

#### Scenario: Reply type of a service
- **WHEN** `let b: Bool = await clock()` is checked with `clock` of type `Service<Undef, Fixnum>`
- **THEN** the compiler reports that a `Fixnum` is used where a `Bool` is expected

#### Scenario: Else on an await that cannot fail
- **WHEN** a selector message `await c.get() else e { abort e }` is checked
- **THEN** the compiler reports that only a requestor replies with an error, so the `else` must go

#### Scenario: Selector handler without a reply type
- **WHEN** `await c.bump()` names a handler that declares no reply type
- **THEN** the compiler reports that the handler cannot be awaited and that the message is sent instead
