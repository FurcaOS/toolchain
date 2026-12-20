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
