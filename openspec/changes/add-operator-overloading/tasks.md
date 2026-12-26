Each group is a chunk of at most ten minutes of work, without the time of builds and test runs. The work starts on a branch of its own from `main`. The sources in `compile/` and `link/` do not use the new operators (D7).

## 1. Arithmetic: checks (D1, D3, D5)

- [x] 1.1 Tests of the errors: missing method, unsuitable operand, optional left operand, whole number on the left
- [x] 1.2 A table from operators to the names of methods
- [x] 1.3 `check_binary` calls the method for `+ - * / %` when the left operand is a record or an enum value; the errors for other types stay the same
- [x] 1.4 `check_unary` calls `negated`

## 2. Arithmetic: lowering (D6)

- [x] 2.1 A test program with a record, an enum, overloaded methods and a generic record
- [x] 2.2 `lower_binary` and `lower_unary` call the noted method
- [x] 2.3 A test that `a + b` and `a.plus(b)` give the same instructions

## 3. Order (D2)

- [x] 3.1 `<`, `<=`, `>` and `>=` call `compare`; an error when it does not return a `Fixnum`
- [x] 3.2 Lowering with the comparison with 0; a test that the operands are evaluated once and from left to right

## 4. Assignments (D5)

- [x] 4.1 `check_assignment` for `+= -= *= /= %=` on records and enums, with the error when the result does not fit the variable
- [x] 4.2 Lowering for local variables and for fields of actors, with a test for each

## 5. Equality: checks (D4)

- [x] 5.1 Tests of the errors: `equals` that returns no `Bool` or takes another type, operands that are never equal
- [x] 5.2 `==` and `!=` call `equals` for two values of the same record or enum type, optional or not
- [x] 5.3 A comparison with `undef` stays as it is and narrows as before

## 6. Equality: lowering (D4, D6)

- [x] 6.1 The call, and its negation for `!=`
- [x] 6.2 Optional operands: the four cases of `undef` on either side
- [x] 6.3 Tests with a lookup in a dict, and of identity: types without `equals`, `Any`, a protocol, a type parameter

## 7. Other modules and builds

- [x] 7.1 A test with a record from a compiled module
- [x] 7.2 Overloads of other modules get the right function (D10), with a test
- [x] 7.3 Default values are checked for enum cases, handlers and imported modules (D11), with a test
- [x] 7.4 The tests also pass with `--optimize`, for the release profile, and with `--jit on`

## 8. Documentation

- [x] 8.1 `docs/dev/grammar.md`: the table of D1 in §4.8 and the text on `==`, methods in §4.3, the row in §9
- [x] 8.2 `docs/dev/grammar.md`: the text after the example of §8.4 shows its `plus` as an operator; the code stays, as stage 0 compiles a copy of it
- [x] 8.3 On the branch `add-furca-book`, a note in the tasks of that change: equality in chapter 4, operators in chapter 5 and in the reference, and a new copy of the grammar

## 9. Editor (D8)

- [x] 9.1 The extension infers the types of operators on records and enums, with tests

## 10. Finish

- [x] 10.1 `compile/run-tests.sh` and `compile/bootstrap.sh` pass; objects of unchanged sources agree with stage 0
- [x] 10.2 `std/run-tests.sh` and the tests of `docc/` and `editors/vscode/` pass
- [x] 10.3 `openspec validate add-operator-overloading --strict`
- [x] 10.4 After a push, the workflows pass on Linux
