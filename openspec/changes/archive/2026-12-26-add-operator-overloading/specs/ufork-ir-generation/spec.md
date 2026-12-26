## ADDED Requirements

### Requirement: Lowering of operators on records and enums
The compiler SHALL lower an operator that calls a method (`furca-semantic-analysis`) to the same instructions as the call of that method, followed by the comparison of the result with 0 for `<`, `<=`, `>` and `>=`, and by its negation for `!=`. It SHALL evaluate the left operand before the right one, and each of them once. A module that neither has such an operator nor imports an overload SHALL give the same object as before.

#### Scenario: Same code as a call
- **WHEN** one module contains `a + b` and another contains `a.plus(b)` in its place, with `a` and `b` of type `Money`, both built for release
- **THEN** the instructions of the two modules are the same

#### Scenario: Operands once
- **WHEN** both operands of `<` on records are calls
- **THEN** the program makes each call once, the left one first

#### Scenario: Unchanged modules
- **WHEN** `compile/bootstrap.sh` runs with the changed compiler
- **THEN** it reports that the objects agree with those of stage 0 for every module whose source did not change

### Requirement: Names of overloads
Functions with the same name in one module, and methods with the same name in one type, SHALL have different names in the IR and in the object: the first the plain name, each further one the name followed by `#` and its number, from 1 on. Methods SHALL be numbered in the order of their declarations. Functions SHALL be numbered in that order too, but the exported ones before the others, because the interface of a module leaves out functions that are not exported. A module that imports overloads SHALL refer to each by the same name.

#### Scenario: Overloaded method of another module
- **WHEN** an imported record `Money` has the methods `over(n: Fixnum) -> Money` and `over(other: Money) -> Fixnum`, and the program calls `Money(600).over(Money(200))`
- **THEN** the second method runs, and the result is 3

#### Scenario: Overload that is not exported
- **WHEN** a module declares `fn half(b: Bool)` and after it `export fn half(n: Fixnum)`, and another module calls `half(8)`
- **THEN** the exported function runs, and calls of both functions in their own module run the right one as well

## MODIFIED Requirements

### Requirement: Division and remainder
The compiler SHALL lower `/` and `%`, and `/=` and `%=`, on fixnums to one `alu div`, which leaves the remainder under the quotient (vm.md), and keep the quotient for `/` and the remainder for `%`.

#### Scenario: Division in a handler
- **WHEN** a handler sends `(true, n / 2)` for `n` = 84
- **THEN** it sends the pair of `#t` and 42, and the stack below holds what it held before the division
