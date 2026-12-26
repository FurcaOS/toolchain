## ADDED Requirements

### Requirement: Cyclic type aliases
The compiler SHALL report an error for a type alias that names itself, directly or through other aliases. A record or enum that contains itself SHALL stay valid.

#### Scenario: Two aliases
- **WHEN** a module declares `type A = B` and `type B = A` and uses `A` in a function
- **THEN** the compiler reports the cycle once, at the first of the two declarations, and exits with status 1

#### Scenario: Alias inside a type
- **WHEN** a module declares `type A = [A]`
- **THEN** the compiler reports the cycle

#### Scenario: Recursive record
- **WHEN** a module declares `record Node(next: Node?)` and `type Link = Node?`
- **THEN** it compiles

#### Scenario: Unused aliases
- **WHEN** a module declares `type A = B` and `type B = A` and uses neither
- **THEN** the compiler reports the cycle

#### Scenario: Growing alias
- **WHEN** a module declares `type A<T> = A<[T]>`
- **THEN** the compiler reports the cycle

### Requirement: Cyclic default values
The compiler SHALL report an error for a default value of a parameter or field that needs itself, directly or through the default values that calls in it leave out.

#### Scenario: Two functions
- **WHEN** a module declares `fn f(a: Fixnum = g()) -> Fixnum` and `fn g(a: Fixnum = f()) -> Fixnum`
- **THEN** the compiler reports the cycle once, at the first of the two default values, and exits with status 1

#### Scenario: Two records
- **WHEN** a module declares `record A(b: B = B())` and `record B(a: A = A())`
- **THEN** the compiler reports the cycle

#### Scenario: Argument given
- **WHEN** a module declares `fn f(a: Fixnum = g(1)) -> Fixnum` and `fn g(a: Fixnum = f()) -> Fixnum`
- **THEN** it compiles, because the call of `g` leaves out no argument

### Requirement: Cyclic conformances of protocols
The compiler SHALL report an error for a protocol that conforms to itself, directly or through other protocols.

#### Scenario: Two protocols
- **WHEN** a module declares `protocol A: B` and `protocol B: A`
- **THEN** the compiler reports the cycle and exits with status 1

#### Scenario: Protocols that name each other in handlers
- **WHEN** a handler of `protocol A` takes a `B` and a handler of `protocol B` takes an `A`
- **THEN** the module compiles

### Requirement: Import cycles
When the interfaces of the imported modules lead back to the module that is compiled, or to a module on the way, the compiler SHALL report the cycle once, in the form `import cycle: a -> b -> c -> a`, where `a -> b` means that `a` imports `b`. The position SHALL be the import in the compiled source that leads to the cycle. It SHALL NOT report other errors that only follow from the cycle, and SHALL write no object.

#### Scenario: Two modules
- **WHEN** the object of `b` imports `a`, and `a` is changed to import `b` and compiled
- **THEN** the compiler reports `import cycle: a -> b -> a` at the import in `a`, and exits with status 1

#### Scenario: Chain of three modules
- **WHEN** the object of `b` imports `c`, the object of `c` imports `a`, and `a` is changed to import `b` and compiled
- **THEN** the compiler reports `import cycle: a -> b -> c -> a` at the import in `a`

#### Scenario: Alias through the chain
- **WHEN** the modules of a chain of three each export a type alias to the alias of the module that they import
- **THEN** the compiler ends with the import cycle as its only error

#### Scenario: Module outside the cycle
- **WHEN** `m` imports `a`, and the objects of `a` and `b` import each other
- **THEN** the compiler reports `import cycle: a -> b -> a` at the import in `m`

#### Scenario: Diamond
- **WHEN** `a` imports `b` and `c`, which both import `d`
- **THEN** `a` compiles
