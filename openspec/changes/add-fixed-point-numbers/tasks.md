Each group is a chunk of at most ten minutes of work, without the time of builds and test runs. The work starts after `add-operator-overloading` is done, on a branch of its own from `main`, since it does not depend on the book. The sources in `compile/` and `link/` do not use the new numbers (D11).

## 1. Arithmetic (D1, D3, D4, D5)

- [x] 1.1 `std/fixed.furca` with `scale`, `Fixed`, and the private function for `a * b / c`
- [x] 1.2 The methods `plus`, `minus`, `times`, `over`, `negated`, `compare`, `equals`, `round` and `floor`
- [x] 1.3 The functions `whole` and `ratio`; `#division_by_zero`

## 2. Tests of the arithmetic (D8)

- [x] 2.1 `std/tests/fixed_test.furca` with the scenarios of "Fixed-point numbers", with `Fixed(raw: …)` for now
- [x] 2.2 A table of products and quotients with exact results: both signs, halves, and products that do not fit a fixnum
- [x] 2.3 A program that shows that division by zero aborts with its reason

## 3. Text (D7)

- [x] 3.1 `to_text` without and with `digits`; `#bad_digits`
- [x] 3.2 `parse_fixed`
- [x] 3.3 Tests with the scenarios of "Fixed-point numbers as text", with the largest and the smallest number

## 4. Numbers with a point: lexer and parser (D9)

- [ ] 4.1 Tests of the tokens and of the errors: too many places, `.5`, `1.`, `007.5`, `1.5e3`, `2.5.round()`
- [ ] 4.2 The token in `lex_lit.furca`, also at the end of a line, where a `;` is inserted
- [ ] 4.3 `Literal.Fixed` in expressions and patterns, with its sign in patterns; the output of the syntax tree

## 5. Numbers with a point: module `std.fixed` (D10)

- [ ] 5.1 The module notes the first number; the importer loads `std.fixed` for it, also for interfaces
- [ ] 5.2 The resolver finds `Fixed` without declaring a name; the object lists the module among its imports
- [ ] 5.3 Errors: module not found, and a number with a point in `std.fixed` itself

## 6. Numbers with a point: checks (D9, D10)

- [ ] 6.1 The type `Fixed`; the folded `-`; rule 10 with a message that shows the number as written
- [ ] 6.2 Values of constants, default values
- [ ] 6.3 Patterns, and the coverage of `match`

## 7. Numbers with a point: lowering (D10)

- [ ] 7.1 A constant quad in expressions, constants and patterns
- [ ] 7.2 A test program with the scenarios of "Numbers with a point", in two modules
- [ ] 7.3 The tests also pass with `--optimize`, for the release profile, and with `--jit on`

## 8. Checks of the library (D8)

- [ ] 8.1 The tests of groups 2 and 3 use numbers with a point where that is easier to read
- [ ] 8.2 `std/check-names.sh` finds methods of exported records that no test calls; try it with a method that has no test
- [ ] 8.3 `pay`: a program that uses only `+` holds nothing of `std.text`
- [ ] 8.4 The module builds for all targets and profiles

## 9. Editor (D11)

- [ ] 9.1 Lexer and parser of the extension, with the errors of the compiler
- [ ] 9.2 The type in hovers, and the highlighting; tests for both

## 10. Documentation

- [ ] 10.1 `docs/dev/grammar.md`: §3.5, §4.8, §4.9, §6 rule 10, §9 and Appendix A
- [ ] 10.2 Documentation comments with ranges, rounding, overflow, cost and `price * 3.0`; `furca-docc` makes the page without a warning
- [ ] 10.3 `std/README.md`: a row in the table of modules, and what to know about whole numbers
- [ ] 10.4 A note in the tasks of `add-furca-book`: fractional numbers in chapters 2 and 3, where they say that there are none, and in reference chapter 9; the definition for highlighting; a new copy of the grammar

## 11. Finish

- [ ] 11.1 `compile/run-tests.sh` and `compile/bootstrap.sh` pass; objects of unchanged sources agree with stage 0
- [ ] 11.2 `std/run-tests.sh` passes, without and with `FURCA_TEST_OPTIONS="--jit on"`; the tests of `docc/` and `editors/vscode/` pass
- [ ] 11.3 `openspec validate add-fixed-point-numbers --strict`
- [ ] 11.4 After a push, the workflows pass on Linux
