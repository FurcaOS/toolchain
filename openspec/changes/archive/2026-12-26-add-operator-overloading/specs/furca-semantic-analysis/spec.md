## ADDED Requirements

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
