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

### Requirement: Operators of records and enums
When the left operand of an operator has a record or enum type, the compiler SHALL check the operation as a call of a method of that type with the right operand as its argument, by the rules for method calls, those for overloaded methods included. The methods SHALL be `plus` for `+`, `minus` for `-`, `times` for `*`, `over` for `/` and `remainder` for `%`, and the type of the operation SHALL be the return type of the method. A unary `-` SHALL call `negated` without an argument.

`<`, `<=`, `>` and `>=` SHALL call `compare`, which returns a `Fixnum`, and SHALL compare its result with 0. The type of the operation SHALL be `Bool`.

An assignment with an operator, such as `x += y`, SHALL be checked as `x = x + y`.

When the type has no such method, or when `compare` returns another type, the compiler SHALL report an error that names the operator and the method. A right operand that no method of that name takes SHALL be reported like an argument of a call. An operation with an error SHALL NOT cause errors of the operations that contain it. An operator whose left operand has another type SHALL keep its meaning and its errors. The other operators SHALL NOT call methods.

#### Scenario: Arithmetic
- **WHEN** a module declares `record Money(cents: Fixnum)` with methods `plus(other: Money) -> Money` and `times(n: Fixnum) -> Money`, and evaluates `Money(250) * 3 + Money(100)`
- **THEN** it compiles, the expression has the type `Money`, and its `cents` are 850

#### Scenario: Overloaded method
- **WHEN** `Money` has the methods `over(n: Fixnum) -> Money` and `over(other: Money) -> Fixnum`
- **THEN** `Money(600) / 2` has the type `Money`, and `Money(600) / Money(200)` is the fixnum 3

#### Scenario: Order
- **WHEN** `Money` has a method `compare(other: Money) -> Fixnum` that orders by `cents`
- **THEN** `Money(1) < Money(2)` and `Money(2) >= Money(2)` are `true`, and `Money(1) > Money(2)` is `false`

#### Scenario: Negative value
- **WHEN** `Money` has a method `negated() -> Money`
- **THEN** `-Money(5)` calls it

#### Scenario: Assignment with an operator
- **WHEN** an actor has the field `var total: Money` and a handler contains `total += price` with `price` of type `Money`
- **THEN** the field holds the result of `total.plus(price)`

#### Scenario: Record of another module
- **WHEN** `Money` is imported from a compiled module
- **THEN** its operators work without the source of that module

#### Scenario: Missing method
- **WHEN** a module evaluates `Money(3) % Money(2)` and `Money` has no method `remainder`
- **THEN** the compiler reports at the operation that `Money` has no method `remainder` for `%`

#### Scenario: Unsuitable operand
- **WHEN** a module evaluates `Money(3) + 1` and the only `plus` takes a `Money`
- **THEN** the compiler reports that a `Fixnum` cannot be used where `Money` is expected

#### Scenario: One error for a chain
- **WHEN** a module evaluates `p + p + p` with a record `p` whose type has no method `plus`
- **THEN** the compiler reports one error, at the first `+`

#### Scenario: Whole number on the left
- **WHEN** a module evaluates `3 * Money(2)`
- **THEN** the compiler reports, as before, that a `Money` cannot be used where a `Fixnum` is expected

#### Scenario: Optional value on the left
- **WHEN** a module evaluates `x + Money(1)` with `x` of type `Money?`
- **THEN** the compiler reports that `x` may be `undef`

### Requirement: Default values
The compiler SHALL check each default value, of a parameter of a function, method, handler or actor and of a field of a record or enum case, against the type of the parameter or field. This SHALL also cover the interfaces of imported modules, so that a call that leaves out an argument computes the same default value in every module.

#### Scenario: Operator in a default value of another module
- **WHEN** a module exports `fn total(m: Money = Money(1) + Money(2)) -> Fixnum = m.cents`, and another module calls `total()`
- **THEN** the result is 3

#### Scenario: Overload as a default value
- **WHEN** a module has two private functions `pick`, one for a `Bool` and one for a `Fixnum`, and exports `fn applied(n: Fixnum, f: fn(Fixnum) -> Fixnum = pick)`
- **THEN** a call `applied(7)` in another module uses the one for a `Fixnum`

#### Scenario: Unsuitable default value of a case
- **WHEN** a module declares `enum Offer { case Fixed(price: Money = 5) }`
- **THEN** the compiler reports that a `Fixnum` cannot be used where `Money` is expected

### Requirement: Equality of records and enums
When both operands of `==` have the same record or enum type, and that type has a method `equals`, the compiler SHALL check the operation as a call of it. The method takes the right operand and returns a `Bool`; when none of the methods `equals` does, the compiler SHALL report an error. `!=` SHALL be the opposite of `==`.

This SHALL also hold when one or both operands have the optional type of that record or enum. Then two operands of which at least one is `undef` SHALL be equal only when both are, and `equals` SHALL be called only when neither is.

In all other cases `==` and `!=` SHALL compare raw values, as before: for types without `equals`, for operands of type `Any`, of a protocol or of a type parameter, for the keys of a dict, and for a comparison with `undef`, which keeps narrowing the type of the other operand. The error for operands that are never equal SHALL stay.

#### Scenario: Equal contents
- **WHEN** `Money` has the method `equals(other: Money) -> Bool` that compares `cents`
- **THEN** `Money(5) == Money(5)` is `true`, and `Money(5) != Money(5)` is `false`

#### Scenario: Type without the method
- **WHEN** `record Point(x: Fixnum)` has no method `equals`
- **THEN** `Point(1) == Point(1)` is `false`, and `p == p` is `true`

#### Scenario: Lookup in a dict
- **WHEN** `prices` has the type `[Symbol: Money]` and holds `Money(5)` for `#tea` only
- **THEN** `prices[#tea] == Money(5)` is `true`, `prices[#milk] == Money(5)` is `false`, and `prices[#milk] == prices[#salt]` is `true`

#### Scenario: Comparison with undef
- **WHEN** a function tests `if price != undef { price.cents }` with `price` of type `Money?`
- **THEN** it compiles, and `equals` is not called

#### Scenario: Identity
- **WHEN** two different values `Money(5)` are compared after they were assigned to names of type `Any`
- **THEN** the result is `false`

#### Scenario: Unsuitable method
- **WHEN** the only method `equals` of a record returns a `Fixnum`, and a module compares two values of it with `==`
- **THEN** the compiler reports that `==` needs an `equals` that returns a `Bool`

#### Scenario: Never equal
- **WHEN** a module evaluates `Money(5) == 5`
- **THEN** the compiler reports, as before, that these types are never equal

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
