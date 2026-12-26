## Why

Operators work on fixnums only. A type for amounts, fractions or vectors has to be used with calls such as `price.times(count).plus(shipping)`, and `==` on two records compares their identity: equal amounts are unequal, without a warning. The planned module `std.fixed` needs both, `price * count + shipping` and an `==` that compares numbers.

## What Changes

- An operator whose left operand is a record or an enum value calls a method of that type, found by its name:

  | Operator | Method |
  |---|---|
  | `+` `-` `*` `/` `%` | `plus`, `minus`, `times`, `over`, `remainder` |
  | `-x` | `negated` |
  | `<` `<=` `>` `>=` | `compare`, whose result is negative, zero or positive |
  | `==` `!=` | `equals` |

- No new syntax. Every record with a method of that name and fitting parameters has the operator, also when it comes from another module. Overloaded methods work as in calls.
- `total += price` is `total = total + price`, also for records.
- **BREAKING**: `==` and `!=` on two values of one record or enum type call `equals` when the type has it. So far they compared the identity, as types without `equals` still do. No record of this repository has such a method.
- `==` also works on optional values, such as the result of a lookup in a dict: `undef` equals only `undef`.
- A missing or unsuitable method is a compile error that names the operator and the method.
- Fixed on the way: calls of an overload from another module always ran the first one, and default values from another module were not checked.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `furca-semantic-analysis`: new requirements for operators on records and enums, their equality, and default values.
- `ufork-ir-generation`: new requirements for the lowering of such operators and for the names of overloads.

## Non-goals

- Operators in generic functions, for a type parameter such as `T: Ordered`, and operators as members of protocols.
- An operator chosen by its right operand: `3 * price` stays an error, `price * 3` works if there is a method for it.
- `==` by content for lists, tuples and dicts, for values of type `Any` or of a protocol, for the keys of dicts, and in patterns.
- Operators for bits, for logic, `|>` and `x[k]`, and operators with new spellings.
- Operators in the value of a constant.
- Use of the operators in the sources of the compiler: stage 0 does not know them.

## Impact

- Changed: the checks and the lowering of operators and assignments in `compile/furca/compile/`, with tests; `docs/dev/grammar.md`; the types that the extension for Visual Studio Code shows.
- Not changed: the lexer, the parser, the object format, the linker and the emulator. Objects of modules that neither use such an operator nor import an overload stay byte-identical.
- The change `add-fixed-point-numbers` builds on this one. The change `add-furca-book` gets a note.
