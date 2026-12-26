# ufork-ir-generation Specification

## Purpose

Lowering of checked modules to uFork IR, and writing it as uFork IR JSON.

## Requirements

### Requirement: Lowering to uFork IR
The compiler SHALL lower every checked module to an in-memory uFork IR module as grammar §7 maps the constructs of the core subset, with one IR definition per top-level declaration and per quad that the declaration needs.

#### Scenario: Record type
- **WHEN** a module declares `record Point(x: Fixnum, y: Fixnum)`
- **THEN** the IR defines a custom type with arity 2 and the constructor builds quads of that type

#### Scenario: Record with more than three fields
- **WHEN** a record has five fields
- **THEN** its quads hold the first two fields in X and Y, and a pair-list of the other three in Z

#### Scenario: String literal
- **WHEN** an expression contains `"hi"`
- **THEN** the IR holds the pair-list `'h','i',nil`

### Requirement: Symbolic tags and atoms
The in-memory IR SHALL keep selector tags as references to a tag block and a position, and atoms as references by name, so that the object writer can turn them into tag relocations and COMDAT groups (object format §4.3, §5.3, §5.4).

#### Scenario: Selector tag in a handler dispatch
- **WHEN** an actor has a handler `on read() -> Any` for the protocol `Cell` without `at`
- **THEN** its dispatch compares the selector against a reference to block `Cell#tags` at position 0, not against a number

#### Scenario: Protocol with at
- **WHEN** a protocol is declared `protocol Cell at -1`
- **THEN** its block is fixed at the base −1 and its first member has the tag −1

### Requirement: Generated aborts
Code that the compiler generates to abort SHALL push the reason `kind,site` of object format §8.7: the atom of the kind (`#assert`, `#pattern`, `#type_check`, `#index` or `#no_handler`) and the address of the instruction that pushes the reason.

#### Scenario: Failed pattern
- **WHEN** `let debug is Actor = caps[debug_key]` is compiled
- **THEN** the failure branch pushes a pair of `#pattern` and a reference to the pushing instruction, then executes `end abort`

### Requirement: IR JSON output
On request, the compiler SHALL write the IR of a module as uFork IR JSON (uFork `docs/ir.md`): a `{"lang": "uFork", "ast": <module>}` document with `debug` objects carrying `src`, `start` and `end` in code points. Because uFork IR cannot express tag blocks or program-wide atoms, the JSON SHALL use tags placed for the module alone, from 0 upward unless `at` fixes them, and atoms as private definitions; the output SHALL state this in a top-level `"furca"` property.

#### Scenario: Load in uFork tools
- **WHEN** the IR JSON of a module that imports only uFork assembly modules is given to uFork's JavaScript loader
- **THEN** it loads without error

#### Scenario: Debug ranges
- **WHEN** the IR JSON is written for a debug build
- **THEN** every instruction has a `debug` object whose range covers the source of the expression that produced it

#### Scenario: Deterministic output
- **WHEN** the same module is compiled twice
- **THEN** the two IR JSON files are byte for byte the same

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
The compiler SHALL lower `/` and `%`, and `/=` and `%=`, on fixnums to one `alu div`, which leaves the remainder under the quotient (vm.md), and keep the quotient for `/` and the remainder for `%`.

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

### Requirement: Procedures from other languages
A name that an import item takes from a module given by a source string, with a function type, SHALL be treated as the address of code. A call SHALL push the arguments from left to right and the return address, and enter that code directly; the result is what the code leaves in their place. When such a name is used as a value, the compiler SHALL make a function value that passes its arguments on to the code. Function values that a Furca module exports SHALL be called as before.

#### Scenario: Call of an assembly procedure
- **WHEN** a module imports `{ len: fn([Any]) -> Fixnum }` from `"https://ufork.org/lib/list.asm"` and evaluates `len([7, 8, 9]) + 1`
- **THEN** the program computes 4, and the IR has no `part` between the arguments and the entry of `len`

#### Scenario: Several arguments
- **WHEN** `nth: fn([Any], Fixnum) -> Any` from the same module is called as `nth([7, 8, 9], 2)`
- **THEN** the result is 8

#### Scenario: Procedure as a value
- **WHEN** `len` is passed to a parameter `f: fn([Any]) -> Fixnum`, and `f([7, 8])` is evaluated there
- **THEN** the result is 2

#### Scenario: Constant alias
- **WHEN** a module declares `export const size = len`, and another module calls `size([7, 8])`
- **THEN** the result is 2

### Requirement: Function values of imported functions
Each function that a module imports and uses as a value SHALL have a function value of its own, also when it imports functions with the same original name from several modules.

#### Scenario: Two functions with the same name
- **WHEN** a module imports `compare as a` from `std.text` and `compare as b` from `std.math`, and passes both as values
- **THEN** each value calls its own function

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

### Requirement: Lowering of numbers with a point
The compiler SHALL lower a number with a point to a constant of the program, a quad of the type `Fixed` of `std.fixed`, and SHALL NOT call the constructor when the program runs. The object SHALL record `std.fixed` among the modules that it imports. The object of a module without such a number SHALL be the same as before.

#### Scenario: Constant data
- **WHEN** a function contains `12.99`
- **THEN** its IR pushes a constant quad with the raw value 129900, and contains no instruction that makes a quad for it

#### Scenario: Module without such numbers
- **WHEN** a module without a number with a point and without an import of `std.fixed` is compiled
- **THEN** its object does not name `std.fixed`
