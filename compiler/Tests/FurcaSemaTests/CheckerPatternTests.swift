import Testing
@testable import FurcaSema

@Suite("Type checking: patterns and match")
struct CheckerPatternTests {
    static let e = "enum E { case A, B, C(x: Fixnum) }\n"
    static let p = "record P(x: Fixnum, y: Fixnum)\n"

    @Test("Exhaustive matches have no errors", arguments: [
        e + "fn f(e: E) -> Fixnum = match e { A => 1, B => 2, C(x) => x }",
        e + "fn f(e: E) -> Fixnum = match e { A | B => 1, C(_) => 2 }",
        e + "fn f(e: E) -> Fixnum = match e { A => 1, _ => 2 }",
        e + "fn f(e: E) -> Fixnum = match e { E.A => 1, E.B => 2, E.C(x: n) => n }",
        "fn f(b: Bool) -> Fixnum = match b { true => 1, false => 0 }",
        "fn f(x: Fixnum?) -> Fixnum = match x { undef => 0, n => n }",
        "fn f(x: Fixnum?) -> Fixnum = match x { undef => 0, n is Fixnum => n }",
        "fn f(xs: List<Fixnum>) -> Fixnum = match xs { [] => 0, [x, ...rest] => x }",
        "fn f(xs: List<Fixnum>) -> Fixnum = match xs { [] => 0, [x] => x, [x, y, ...r] => y }",
        // Two lists, where wildcards cover the tails: once looped without end.
        "fn f(a: [Fixnum], b: [Fixnum]) -> Fixnum = match (a, b) { ([], []) => 0, ([], _) => 1, (_, []) => 2, ([c, ...x], [d, ...y]) => 3 }",
        "fn f(x: Any) -> Fixnum = match x { n is Fixnum => n, _ => 0 }",
        "fn f(x: Fixnum) -> Fixnum = match x { 1 => 1, n => n }",
        "fn f(p: (Fixnum, Bool)) -> Fixnum = match p { (n, true) => n, (_, false) => 0 }",
        "fn f(x: Any) -> Fixnum = match x { (a is Fixnum, 1) | (1, a is Fixnum) => a, _ => 0 }",
        p + "fn f(p: P) -> Fixnum = match p { P(x, y) => x + y }",
        p + "fn f(p: P) -> Fixnum = match p { P(y: b) => b }",
    ])
    func exhaustive(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Scenario: non-exhaustive match")
    func nonExhaustive() {
        #expect(rendered("enum E { case A, B }\nfn f(e: E) -> Fixnum = match e { A => 1 }") == """
            t.furca:2:30: error: the match is not exhaustive: the case 'B' is not covered (rule 20)
            fn f(e: E) -> Fixnum = match e { A => 1 }
                                         ^

            """)
    }

    @Test("A match covers every value of its operand (rule 20)", arguments: [
        (e + "fn f(e: E) -> Fixnum = match e { A => 1 }",
         "the match is not exhaustive: the cases 'B', 'C' are not covered (rule 20)"),
        (e + "fn f(e: E) -> Fixnum = match e { A => 1, B => 2, C(x) if x > 0 => x }",
         "the match is not exhaustive: the case 'C' is not covered (rule 20)"),
        ("fn f(b: Bool) -> Fixnum = match b { true => 1 }",
         "the match does not cover every value of type 'Bool'; add an arm such as '_' (rule 20)"),
        ("fn f(x: Fixnum?) -> Fixnum = match x { n is Fixnum => n }",
         "the match is not exhaustive: 'undef' is not covered (rule 20)"),
        ("fn f(xs: List<Fixnum>) -> Fixnum = match xs { [x, ...rest] => x }",
         "the match is not exhaustive: '[]' is not covered (rule 20)"),
        ("fn f(xs: List<Fixnum>) -> Fixnum = match xs { [] => 0, [x] => x }",
         "the match is not exhaustive: some lists of the form '[x, ...rest]' are not covered (rule 20)"),
        ("fn f(x: Any) -> Fixnum = match x { n is Fixnum => n }",
         "the match does not cover every value of type 'Any'; add an arm such as '_' (rule 20)"),
        ("fn f(a: [Fixnum], b: [Fixnum]) -> Fixnum = match (a, b) { ([], []) => 0, (_, []) => 2, ([c, ...x], [d, ...y]) => 3 }",
         "the match does not cover every value of type '([Fixnum], [Fixnum])'; add an arm such as '_' (rule 20)"),
        ("fn f(p: (Fixnum, Bool)) -> Fixnum = match p { (n, true) => n }",
         "the match does not cover every value of type '(Fixnum, Bool)'; add an arm such as '_' (rule 20)"),
    ])
    func coverage(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Patterns are checked against the matched type", arguments: [
        (e + "fn f(e: E) -> Fixnum = match e { A => 1, B => 2, C(true) => 3, C(_) => 4 }",
         "a pattern of type 'Bool' never matches a value of type 'Fixnum'"),
        (e + "fn f(e: E) -> Fixnum = match e { A => 1, B => 2, C => 3 }", "'C' has fields; match them with 'C(…)'"),
        (e + "fn f(e: E) -> Fixnum = match e { A(1) => 1, _ => 3 }", "'A' has no fields; write it without '(…)'"),
        ("fn f(x: Fixnum) -> Fixnum = match x { #a => 1, n => n }",
         "a pattern of type 'Symbol' never matches a value of type 'Fixnum'"),
        (p + "fn f(p: P) -> Fixnum = match p { P(x) => x }", "'P' has 2 fields; match the rest with '_'"),
    ])
    func patternTypes(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Bindings get the types of what they match; constructors are resolved")
    func bindings() {
        let (model, errors) = analyze(Self.e + "fn f(e: E) -> Fixnum = match e { C(x: n) => n, _ => 0 }")
        #expect(errors == [])
        let n = model.symbols.first { $0.name == "n" }!
        #expect(model.symbolTypes[n.id] == .fixnum)
        let c = model.symbols.first { $0.name == "C" && $0.kind == .enumCase }!
        #expect(model.targets.values.contains(c.id))
    }

    @Test("Narrowing with 'is', '!= undef' and 'if let' (§4.10)")
    func narrowing() {
        #expect(analyze("fn f(x: Any) -> Fixnum { if let n is Fixnum = x { return n }\n return 0 }").errors == [])
        #expect(analyze("fn f(x: Any) -> Fixnum = if x is Fixnum { x } else { 0 }").errors == [])
        #expect(analyze("fn f(x: Fixnum?) -> Fixnum = if x != undef { x } else { 0 }").errors == [])
        #expect(analyze("fn f(x: Fixnum?) -> Fixnum = if x == undef { 0 } else { x }").errors == [])
        #expect(analyze("fn f(x: Fixnum?) -> Fixnum = if x == undef { x } else { 0 }").errors
                == ["a value of type 'Fixnum?' may be undef; test it before it is used as 'Fixnum'"])
    }
}
