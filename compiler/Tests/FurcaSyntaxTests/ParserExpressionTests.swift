import Testing
@testable import FurcaSyntax

@Suite("Parser: operator expressions", .timeLimit(.minutes(1)))
struct ParserExpressionTests {
    // MARK: Precedence (grammar §4.8)

    @Test("Operators bind by the levels of grammar §4.8", arguments: [
        ("a + b * c", "(+ a (* b c))"),
        ("a * b + c", "(+ (* a b) c)"),
        ("a - b - c", "(- (- a b) c)"),
        ("a / b % c", "(% (/ a b) c)"),
        ("a << b + c", "(<< a (+ b c))"),
        ("a >> b >>> c", "(>>> (>> a b) c)"),
        ("a & b << c", "(& a (<< b c))"),
        ("a ^ b & c", "(^ a (& b c))"),
        ("a | b ^ c", "(| a (^ b c))"),
        ("a |> f | g", "(|> a (| f g))"),
        ("a |> f |> g", "(|> (|> a f) g)"),
        ("a == b | c", "(== a (| b c))"),
        ("flags & mask == 0", "(== (& flags mask) 0)"),
        ("a < b && c >= d", "(&& (< a b) (>= c d))"),
        ("a || b && c", "(|| a (&& b c))"),
        ("a && b || c && d", "(|| (&& a b) (&& c d))"),
        ("x is List<Fixnum> && y", "(&& (is x List<Fixnum>) y)"),
        ("a + b is Fixnum", "(is (+ a b) Fixnum)"),
    ])
    func precedence(text: String, expected: String) {
        let result = shape(text)
        #expect(result.errors == [])
        #expect(result.shape == expected)
    }

    @Test("Prefix operators bind tighter than every binary operator", arguments: [
        ("-a * ~b", "(* (- a) (~ b))"),
        ("!x || y && z", "(|| (! x) (&& y z))"),
        ("- -a", "(- (- a))"),
        ("-17 + 1", "(+ (- 17) 1)"),
        ("!a == b", "(== (! a) b)"),
    ])
    func prefix(text: String, expected: String) {
        let result = shape(text)
        #expect(result.errors == [])
        #expect(result.shape == expected)
    }

    @Test("Parentheses override precedence")
    func parenthesesOverridePrecedence() {
        #expect(shape("(a + b) * c").shape == "(* (paren (+ a b)) c)")
        #expect(shape("a - (b - c)").shape == "(- a (paren (- b c)))")
    }

    // MARK: Primary expressions

    @Test("Literals, names and self are primary expressions", arguments: [
        ("16#FF", "Expr.literal 0..<5 255"),
        ("'A'", "Expr.literal 0..<3 'A'"),
        ("#ok", "Expr.literal 0..<3 #ok"),
        ("undef", "Expr.literal 0..<5 undef"),
        ("`if`", "Expr.name 0..<4 if"),
        ("Point", "Expr.name 0..<5 Point"),
        ("self", "Expr.self 0..<4"),
    ])
    func primary(text: String, expected: String) {
        let result = parseExpression(text)
        #expect(result.errors == [])
        #expect(result.dump == expected + "\n")
    }

    /// Scenario "Grouping and tuples" (furca-parsing spec).
    @Test("(a) groups and (a, b) is a tuple")
    func groupingAndTuples() {
        let grouped = parseExpression("(a)")
        #expect(grouped.errors == [])
        #expect(grouped.dump == """
            Expr.paren 0..<3
              Expr.name 1..<2 a

            """)
        let tuple = parseExpression("(a, b)")
        #expect(tuple.errors == [])
        #expect(tuple.dump == """
            Expr.tuple 0..<6
              - Expr.name 1..<2 a
              - Expr.name 4..<5 b

            """)
        #expect(shape("(a, b, c,)").shape == "(tuple a b c)")
        #expect(shape("(\n  a,\n  b\n)").shape == "(tuple a b)")
    }

    @Test("Lists and dicts", arguments: [
        ("[]", "[]"),
        ("[1]", "[1]"),
        ("[1, 2,]", "[1 2]"),
        ("[a, ...rest]", "[a ...rest]"),
        ("[a, b, ...rest,]", "[a b ...rest]"),
        ("[:]", "[:]"),
        ("[k: 1]", "[k: 1]"),
        ("[#a: 1, #b: x + 1,]", "[#a: 1 #b: (+ x 1)]"),
        ("[\n  1,\n  2\n]", "[1 2]"),
    ])
    func collections(text: String, expected: String) {
        let result = shape(text)
        #expect(result.errors == [])
        #expect(result.shape == expected)
    }

    @Test("A dict entry dumps its key and value")
    func dictDump() {
        #expect(parseExpression("[k: 1]").dump == """
            Expr.dict 0..<6
              - DictEntry
                key: Expr.name 1..<2 k
                value: Expr.literal 4..<5 1

            """)
    }

    // MARK: Errors

    /// Scenario "Chained comparison" (furca-parsing spec).
    @Test("Comparisons do not chain")
    func chainedComparison() {
        let message = "comparisons do not chain; write 'a < b && b < c'"
        #expect(shape("a < b < c") == ("(< (< a b) c)", [message]))
        #expect(shape("a == b is T").errors == [message])
        #expect(shape("x is T == y").errors == [message])
        #expect(shape("(a < b) < c").errors == [])
        #expect(shape("a < b && b < c").errors == [])

        let module = parse("const ok = a < b < c")
        #expect(module.errors == [message])
    }

    @Test("Malformed primary expressions", arguments: [
        ("()", "there is no empty tuple; '()' is not a value"),
        ("(a,)", "there is no one-element tuple; remove the ','"),
        ("(a b)", "expected ',' or ')', found name 'b'"),
        ("[...xs]", "a list needs an element before '...'; '[...xs]' is written 'xs'"),
        ("[a: 1, b]", "expected ':' and the value of the entry, found ']'"),
        ("[a, b: 1]", "expected ',' or ']', found ':'"),
        ("[1\n 2]", "expected ',' or ']', found end of line"),
        ("1 +", "expected an expression, found end of file"),
        ("a * )", "expected an expression, found ')'"),
    ])
    func malformed(text: String, message: String) {
        #expect(shape(text).errors.first == message)
    }

    @Test("A line break before a binary operator continues the expression")
    func lineBreakBeforeOperator() {
        #expect(shape("a\n  + b\n  * c").shape == "(+ a (* b c))")
        #expect(shape("a &&\n  b").shape == "(&& a b)")
    }
}
