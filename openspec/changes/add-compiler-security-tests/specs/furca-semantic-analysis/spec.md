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
