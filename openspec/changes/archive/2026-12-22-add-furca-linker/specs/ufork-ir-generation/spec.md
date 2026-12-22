## ADDED Requirements

### Requirement: Lowering of await
The compiler SHALL lower an `await` to `actor create` of a continuation actor whose state is a copy of the stack at the `await` and whose code restores that stack, pushes the reply and continues with the rest of the handler. It SHALL send a service `k,args`, or just `k` without arguments, a selector handler `tag,k,request`, and a requestor `to_cancel,k,input` with `to_cancel` set to `undef`, and SHALL commit the transaction after the send. The reply SHALL be checked against its type when it arrives. A requestor's `#f,error` SHALL run the `else` block with the error bound, or abort with the error as the reason when there is no `else`. A handler that awaits SHALL keep `self` and copies of its fields on the stack, and SHALL store fields that it assigned before an `await` with `become` at that `await`, only in the actor of the handler.

#### Scenario: Await of a service
- **WHEN** `boot` executes `let n = await s(5)`
- **THEN** it creates a continuation actor `k`, sends `k,5` to `s` and commits, and `k` continues `boot` with `n` bound to the reply

#### Scenario: Fields and self after an await
- **WHEN** a handler of an actor `A` assigns its field `total`, awaits a reply and then evaluates `total` and `self`
- **THEN** `A` holds the new `total` once the `await` commits, and the continuation reads the copy of `total` and the capability of `A`

#### Scenario: Failed requestor without else
- **WHEN** a requestor replies `#f,#refused` to an `await` without `else`
- **THEN** the continuation aborts with the reason `#refused`

### Requirement: Division and remainder
The compiler SHALL lower `/` and `%`, and `/=` and `%=`, to one `alu div`, which leaves the remainder under the quotient (vm.md), and keep the quotient for `/` and the remainder for `%`.

#### Scenario: Division in a handler
- **WHEN** a handler sends `(true, n / 2)` for `n` = 84
- **THEN** it sends the pair of `#t` and 42, and the stack below holds what it held before the division

### Requirement: Stack indices beyond the machine's range
The IR generator SHALL emit `pick`, `roll`, `drop` and `dup` only with operands from −32 to +31, the range that the machine accepts. Reaching deeper, it SHALL set the top 30 items aside as one list with `pair 29` until the item is in reach, and restore them with `part 29`; `drop` SHALL be split into drops of at most 31. The state that an `await` copies SHALL be packed the same way when it holds more than 32 items, and unpacked in the reverse order.

#### Scenario: A function of 40 parameters
- **WHEN** a function with 40 parameters reads its first parameter and assigns a local below them
- **THEN** no instruction has an index outside −32 to +31, and the function computes the same value as with direct indices

#### Scenario: Await with a deep stack
- **WHEN** a boot handler with 34 locals awaits a reply
- **THEN** the continuation restores all 34 locals

### Requirement: Local functions that capture
A local function SHALL take the variables it captures as parameters after its own (lambda lifting). A call by name SHALL push their values; inside the function, its recursive calls SHALL pass the values bound to those parameters. A local function used as a value SHALL be a closure whose environment holds the captured values, which its code unpacks into those parameters.

#### Scenario: Recursion with a capture
- **WHEN** `fn go(n: Fixnum) -> Fixnum = if n == 0 { p - q } else { go(n - 1) + 1 }` is declared inside a function with parameters `p` and `q`, and called as `go(3)` and through `let f = go` as `f(2)`
- **THEN** both calls see `p` and `q`
