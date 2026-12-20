# Specification feedback

Gaps and contradictions that the implementation found in `docs/dev/grammar.md`
and `docs/dev/object-format.md`. Task group 46 resolves them in the documents.

## Grammar

- G1 (group 12): §4.8 says `x |> f(a)` means `f(x, a)` but the grammar lets any
  `BitOrExpr` stand right of `|>`. The parser rejects literals, operators and
  collections there: "the right operand of '|>' is a function or a call".
- G2 (group 11): `[...xs]` is not an expression either (the list body needs an
  element before `...`), as for patterns; the parser says so with a hint.
- G3 (group 15): `var` and `let` mark only actor state parameters (§4.5); the
  grammar's `Param` has no such marker elsewhere, so the parser reports them in
  functions, records and lambdas.
- G4 (group 16): §5 rule 9 says assignments do not chain; §4.7 does not say that
  only a name is assigned (`a.b = 1`). The parser reports both.
- G5 (group 17): every example of §8 parses without a diagnostic; no change to
  the grammar was needed for the parser.
- G6 (group 18): grammar §4 writes `UpperId` and `LowerId` for declaration
  names, and §6 rule 1 repeats it as a rule outside the grammar. The parser
  takes any identifier there and semantic analysis reports the case, so that
  "a record name must be an UpperId" (spec scenario) is reported and the parse
  goes on. The grammar could write `Identifier` in those places.
- G7 (group 18): rule 9 says a name is declared once per scope, rule 27 allows
  functions and handlers that share a name; the resolver treats functions of
  one name in one scope as an overload set and reports every other duplicate.
