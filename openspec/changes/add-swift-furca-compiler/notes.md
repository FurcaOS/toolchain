# Specification feedback

Gaps and contradictions that the implementation found in `docs/dev/grammar.md`
and `docs/dev/object-format.md`. Task group 46 resolved them in draft 1.2 of
both documents: G1–G4, G6 and G7 in grammar §4.8 and §6 rules 1, 7 and 9; I1 in
grammar §7; I2 in object format §4.1; I3 in §10.2; I5 in §5.2. G5 needed no
change. I4 concerns a test, not the documents, and stays open until the test
runs against a uFork checkout. The interface text is canonical (§5.7).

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

## IR and objects

- I1 (group 33): stack effects that uFork `docs/ir.md` does not spell out and
  the lowering assumes: `quad n` takes Z Y X T with T on top and `quad -n` is
  its inverse; `actor send` takes the message and then the target on top
  (as object format §10.2 shows); `actor post` takes message, target and
  sponsor; `actor create` and `become` take the state and then the code on
  top; `dict set` takes dict, key, value; `part n` leaves the tail and then
  the heads with the first on top; `msg n` and `state n` index like `nth`.
  List type tests are shallow; `%` is computed as a − (a / b) × b.
- I2 (group 37): the qualifier numbers of `sponsor`, `actor`, `dict`, `deque`,
  `alu`, `cmp` and `end` come from uFork `ufork.js` (`end abort` −1, `stop` 0,
  `commit` +1); object format §4.1 names only `end commit`. The object format
  could list them, as emulator design §7.2 lists the op-codes.
- I3 (group 38): §10.2 shows one translation of `hello` with 12 instructions
  and 14 relocations; the compiler's translation copies with `pick` and
  cleans the stack before `end commit`, giving 17 instructions and 19
  relocations. The relocations follow §4.3 in both.
- I4 (group 34): the uFork JavaScript loader test runs only when `UFORK_SRC`
  is set and assumes `vm/js/ufork.js` exports `make_core` with `h_load`; it
  has not been run against a uFork checkout.
- I5 (group 39): the IR names the custom type of an enum case `E.C.type` and
  a field-less case's value `E.C`; symbols use these names, while §5.2 gives
  the custom type the name `E.C`.
