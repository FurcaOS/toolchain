## Context

`check_binary` in `compile/furca/compile/check_expr.furca` accepts only fixnums for arithmetic, bits and order. For `==` it accepts any two types that can have a common value, and the lowering emits `cmp eq`, which compares pairs, dicts and records by identity. Methods, overloaded methods and records from other modules work already. The operator `|>` is already checked and lowered as a call.

What was checked on 2026-12-26 with the current compiler:

- `x + y`, `-x` and `3 * x` with a record `x` are errors, so giving them a meaning changes no program that compiles today.
- Two methods `times(n: Fixnum)` and `times(other: Money)` of one record are told apart by the argument, also when one returns a `Fixnum`.
- `d[1] == Money(5)` compiles and is `false`, although the dict holds a `Money(5)`. The type of the lookup is `Money?`.
- `x.equals(y)` is an error when `x` or `y` is a `Money?`.
- `x == undef` with `x: Money` is an error, since it is never true.
- A method of a protocol that is called on a value of a type parameter compiles to an internal error ("the IR refers to 'Ordered.is_less', which it does not define").
- No record in `compile/`, `link/`, `std/`, `docc/` and the examples of the documentation has a method `equals` or `compare`. Some have `plus` and `times`, with the meaning that the operators give them.

## Goals / Non-Goals

**Goals:**

- `price * count + shipping`, `a < b` and `a == b` for types that a program or a library defines.
- Whoever reads `a + b` can find what it does: the method `plus` of the type of `a`.
- No change for fixnums, neither in the code that is generated nor in the errors.

**Non-Goals:**

- Operators in generic code. They need protocols that can name the type that conforms to them, and working calls of protocol methods on type parameters.
- New operators or precedences.

## Decisions

### D1: Found by the name of the method

| Operator | Call | Result |
|---|---|---|
| `a + b` | `a.plus(b)` | any type |
| `a - b` | `a.minus(b)` | any type |
| `a * b` | `a.times(b)` | any type |
| `a / b` | `a.over(b)` | any type |
| `a % b` | `a.remainder(b)` | any type |
| `-a` | `a.negated()` | any type |
| `a < b`, `<=`, `>`, `>=` | `a.compare(b)`, compared with 0 | `Bool` |
| `a == b`, `a != b` | `a.equals(b)`, negated for `!=` | `Bool` |

The maintainer chose this on 2026-12-26. Grammar, parser, object format and interfaces stay as they are, since a method is in the interface of its module already.

*Alternatives:* a declaration such as `operator fn +(other: Money)` would show the intent, but needs new syntax in the compiler, the editor and the documentation. Protocols such as `Addable` would allow generic code, but need a type `Self` and the missing calls on type parameters.

### D2: One method for the order

`compare` returns a negative number, zero or a positive number, as the functions `compare` of `std.math` and `std.text` do and as `std.map` expects of the function for its keys. One method gives four operators that cannot contradict each other, and `fn (a, b) => a.compare(b)` orders a map.

*Alternative:* `is_less`. Then `a > b` would be `b.is_less(a)` and evaluate the operands in the wrong order, or need temporaries, and `a <= b` would be a negation.

`compare` and `equals` are independent: a type can have one without the other. The documentation says that they should agree.

### D3: The left operand decides

The compiler looks at the static type of the left operand only. If it is a record or an enum, the operator is a call of one of its methods, and the right operand is an argument like any other. For all other types, everything stays as it is. So `price * 3` can work, and `3 * price` cannot.

*Alternative:* looking at both sides, as C++ and Swift do. That needs rules for two candidates, for the sake of a few expressions that can be written the other way round.

An optional left operand is an error, as for a method call: `undef` has no methods.

### D4: Equality

`==` calls `equals` when both operands have the same record or enum type, with or without `?`. With a `?`, the generated code first tests for `undef`. Without this rule, `prices[#tea] == price` would stay a comparison of identities that is silently `false`.

For values of type `Any`, of a protocol or of a type parameter, the compiler does not know the method, and `==` compares identities as before. The same holds for the keys of dicts, which the machine compares, and for patterns, which look at the fields themselves.

A type that has `equals`, but none that fits, is an error and not a comparison of identities, because the author clearly wanted something else.

This is the only change to programs that compile today. A program that needs the identity of such a record can compare names of type `Any`. Inside `equals`, `self == other` calls `equals` again; the documentation warns of that.

### D5: Checking as a call

For a left operand with a record or enum type, `check_binary` calls `call_member` with the identifier of the operation as that of the call. Overloads, generic records, inferred return types and the rules for effects then work as for calls. The method is noted under the identifier of the operation, as for `|>`. The left operand is checked once, first without an expected type; for other types, the check for `Fixnum` follows with the same message as today.

An error about the method points to the whole operation and names the operator: "a value of type 'Money' has no method 'remainder', which '%' calls". A right operand that does not fit is reported as an argument of a call. The type of an operation with an error is `Error`; the operand next to it is then checked without an expected type, so that `a + b + c` does not report that `c` is no fixnum.

An assignment `x += y` is checked in the same way, with the method noted under the identifier of the statement. The method is that of the type that `x` has at this place: after a test of a `var x: Money?` against `undef`, `x += y` works. The result must fit the declared type of `x`.

### D6: Lowering

An operation with a noted method becomes a call with the left operand as the receiver, through the code that lowers method calls. For the order, `0` and the comparison follow. `!=` negates. For optional operands, both values are computed first; when one of them is `undef`, the result is whether both are.

Nothing changes in the optimizer, the native code or the debugger information, since only known instructions are used.

### D7: Not in the compiler's own sources

The committed stage 0 compiles `compile/` and the modules of `link/` that it uses, and does not know the operators. Those sources do not use them until someone renews the seed for another reason. `std/`, `docc/` and the tests are compiled by the new compiler and may use them.

### D8: Editor

The extension infers types for its hovers and says `Fixnum` for every arithmetic operator. It gets the same table. It does not offer to go from an operator to its method.

### D9: Tests

Programs in `compile/tests/modules/` run the operators, with the record in one module and its use in another. `tests/modules.sh` compiles them with the new compiler for both profiles, with and without `--optimize`. The cases of the errors are there too, in `wrong_operators.furca`, and not in `tests/errors/`, whose files stage 0 reads as well. The script also compares the IR of a module with operators with that of the same module with calls; the objects differ in the hash of the source. The bootstrap shows that objects without such operators stay the same.

### D10: Overloads of other modules

Found while testing `Money(600) / Money(200)` with an imported `Money`: the module that declares overloads names them `Money.over` and `Money.over#1`, but an importing module referred to every one of them as `Money.over`. The first overload ran for every call, without an error. This also happened for plain calls and with stage 0. Operators make overloaded methods common, so the fix belongs to this change.

The number of an overload is now part of its symbol, and one function makes the name from it for both sides. Methods get their number when they are declared. Functions get it after all declarations of a module are known, the exported ones first: the interface leaves out a function that is not exported when an exported one has the same name, so an importing module could not count it.

*Alternative:* the signature in the name, as in C++. It would not depend on the order, but would change the names in all objects with overloads and make them harder to read.

### D11: Default values

A call that leaves out an argument computes the default value in the module of the call. For a function of another module, the compiler had resolved the names in the default value, but not checked it. The lowering then did not know the methods that calls and operators mean: `fn total(m: Money = Money(1) + Money(2))` would have added two records as numbers, without an error. The same gap made a method call in such a default value fail when it ran, already before this change.

The checker now goes through the default values in the interfaces of the imported modules before it checks the module itself. Doing it at each call instead would check less, but there are several places that use default values: calls, constructors, constants and operators. Default values are rare, so the pass costs little.

Default values of enum cases and of handlers were not checked in their own module either. All parameters and fields now use the same function.

## Risks / Trade-offs

- [`==` changes its meaning when a record gets a method `equals`] → Marked as breaking, described in the grammar, and no module of the repository is affected.
- [An innocent method called `plus` or `over` becomes an operator] → It could be called before with the same arguments, so nothing happens that a call would not do.
- [`==` can be cheap or expensive, depending on the type] → As with every call. The documentation names the methods.
- [`3 * price` is an error, `price * 3` is not] → The error names both types, and the documentation has this example.
- [A wrong default value of an enum case or a handler becomes an error] → It was an error before by the rules, only not reported.
- [Generic functions such as a `max<T>` cannot use the operators] → They take a function, as `sort` and `std.map` do.
