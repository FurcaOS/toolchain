import Testing
@testable import FurcaSyntax

@Suite("Parser: postfix and compound expressions", .timeLimit(.minutes(1)))
struct ParserCompoundTests {
    static let lambdaMessage =
        "a lambda is never an operand or a callee; put it in parentheses, as in '(fn (x) => x)(1)'"

    // MARK: Postfix suffixes and |>

    @Test("Calls, member access and indexing bind tightest", arguments: [
        ("f()", "(call f)"),
        ("f(a, b)", "(call f a b)"),
        ("f(x: 1, 2,)", "(call f x: 1 2)"),
        ("a.b.c(d)[e]", "(index (call (. (. a b) c) d) e)"),
        ("-a.b(c)", "(- (call (. a b) c))"),
        ("a.b + c[0] * d()", "(+ (. a b) (* (index c 0) (call d)))"),
        ("Shape.Circle(r: 2)", "(call (. Shape Circle) r: 2)"),
        ("a\n  .b", "(. a b)"),
        ("x |> f(a)", "(|> x (call f a))"),
        ("x |> f(a) |> g", "(|> (|> x (call f a)) g)"),
        ("xs |> list.map(f) == ys", "(== (|> xs (call (. list map) f)) ys)"),
    ])
    func postfix(text: String, expected: String) {
        let result = shape(text)
        #expect(result.errors == [])
        #expect(result.shape == expected)
    }

    @Test("A call keeps its argument labels")
    func callDump() {
        let result = parseExpression("f(x: 1, y)")
        #expect(result.errors == [])
        #expect(result.dump == """
            Expr.call 0..<10
              Expr.name 0..<1 f
              args:
                - Argument 2..<6
                  label: x @2..<3
                  value: Expr.literal 5..<6 1
                - Argument 8..<9
                  value: Expr.name 8..<9 y

            """)
    }

    @Test("The right operand of |> is a function or a call", arguments: ["x |> 1 + 2", "x |> [f]", "a |> f | g"])
    func pipeTarget(text: String) {
        #expect(shape(text).errors == ["the right operand of '|>' is a function or a call, as in 'x |> f(a)'"])
    }

    // MARK: Grammar §5 rules 7 and 8

    @Test("create applies to the whole postfix expression (rule 7)")
    func createRule() {
        #expect(shape("create Fib()(10)") == ("(create (call (call Fib) 10))", []))
        #expect(shape("(create Fib())(10)") == ("(call (paren (create (call Fib))) 10)", []))
        #expect(shape("create Cell(0) == c") == ("(== (create (call Cell 0)) c)", []))
    }

    @Test("A lambda extends as far right as possible (rule 8)", arguments: [
        ("fn (x) => x + 1", "(fn (+ x 1))"),
        ("fn (x) => fn (y) => x + y", "(fn (fn (+ x y)))"),
        ("fn (x) => x || y", "(fn (|| x y))"),
        ("(fn (x) => x)(1)", "(call (paren (fn x)) 1)"),
        ("xs.map(fn (x) => x * 2)", "(call (. xs map) (fn (* x 2)))"),
        ("f(fn (a) => a, fn (b) => b)", "(call f (fn a) (fn b))"),
    ])
    func lambdaExtent(text: String, expected: String) {
        let result = shape(text)
        #expect(result.errors == [])
        #expect(result.shape == expected)
    }

    @Test("A lambda is never an operand or a callee (rule 8)", arguments: [
        "1 + fn (x) => x", "-fn (x) => x", "fn (x) { x }(1)", "fn (x) { x } + 1", "fn (x) { x }.y",
    ])
    func lambdaAsOperand(text: String) {
        #expect(shape(text).errors == [Self.lambdaMessage])
    }

    @Test("A lambda has parameters, a return type and an => or block body")
    func lambdaDump() {
        let result = parseExpression("fn (x: Fixnum, y = 2) -> Fixnum => x")
        #expect(result.errors == [])
        #expect(result.dump == """
            Expr.lambda 0..<36
              params:
                - Param 4..<13
                  binding: plain
                  name: x @4..<5
                  type: TypeExpr.named 7..<13
                    NamedType 7..<13
                      name: Fixnum @7..<13
                - Param 15..<20
                  binding: plain
                  name: y @15..<16
                  defaultValue: Expr.literal 19..<20 2
              returnType: TypeExpr.named 25..<31
                NamedType 25..<31
                  name: Fixnum @25..<31
              body: expr
                Expr.name 35..<36 x

            """)
        let block = parseExpression("fn () { a; b }")
        #expect(block.errors == [])
        #expect(block.dump.contains("body: block"))
    }

    // MARK: if and match

    @Test("if, else if and else")
    func ifChain() {
        let result = parseExpression("if a { b } else if c { } else { d; e }")
        #expect(result.errors == [])
        #expect(result.dump == """
            Expr.if 0..<38
              expr
                Expr.name 3..<4 a
              then: Block 5..<10
                statements:
                  - Stmt.expr 7..<8
                    Expr.name 7..<8 b
              else: Expr.if 16..<38
                expr
                  Expr.name 19..<20 c
                then: Block 21..<24
                else: Expr.block 30..<38
                  Block 30..<38
                    statements:
                      - Stmt.expr 32..<33
                        Expr.name 32..<33 d
                      - Stmt.expr 35..<36
                        Expr.name 35..<36 e

            """)
    }

    @Test("if let binds a pattern, and the condition ends before '{' (rule 3)")
    func ifLet() {
        let result = parseExpression("if let n is Fixnum = v { n } else { 0 }")
        #expect(result.errors == [])
        #expect(result.dump == """
            Expr.if 0..<39
              let
                Pattern.typed 7..<18
                  Pattern.binding 7..<8 n
                  TypeExpr.named 12..<18
                    NamedType 12..<18
                      name: Fixnum @12..<18
                Expr.name 21..<22 v
              then: Block 23..<28
                statements:
                  - Stmt.expr 25..<26
                    Expr.name 25..<26 n
              else: Expr.block 34..<39
                Block 34..<39
                  statements:
                    - Stmt.expr 36..<37
                      Expr.literal 36..<37 0

            """)
        #expect(shape("if a < b { a }").errors == [])
    }

    @Test("else before a name belongs to an await, not to the if (rule 10)")
    func elseBeforeName() {
        #expect(shape("if a { b } else e").errors == ["expected the end of the input, found keyword 'else'"])
    }

    @Test("match arms with guards, separated by commas or line breaks")
    func matchArms() {
        let result = parseExpression("match s {\n  Circle(r) => r,\n  _ => 0,\n}")
        #expect(result.errors == [])
        #expect(result.dump == """
            Expr.match 0..<39
              Expr.name 6..<7 s
              arms:
                - MatchArm 12..<26
                  pattern: Pattern.constructor 12..<21
                    path:
                      - Circle @12..<18
                    args:
                      - PatternArg 19..<20
                        pattern: Pattern.binding 19..<20 r
                  body: Expr.name 25..<26 r
                - MatchArm 30..<36
                  pattern: Pattern.wildcard 30..<31
                  body: Expr.literal 35..<36 0

            """)
        let guarded = parseExpression("match c { 0 if a => b }")
        #expect(guarded.dump.contains("guardExpr: Expr.name 15..<16 a"))
        #expect(parseExpression("match x { 0 => a; 1 => b\n _ => c }").errors == [])
        #expect(parseExpression("match x { }").errors == [])
    }

    // MARK: Errors

    @Test("Malformed compound expressions", arguments: [
        ("f(", "expected ',' or ')', found end of file"),
        ("f(a b)", "expected ',' or ')', found name 'b'"),
        ("a.", "expected a member name after '.', found end of file"),
        ("a[1", "expected ']', found end of line"),
        ("fn x", "expected '(' and the parameters of the lambda, found name 'x'"),
        ("fn (X) => 1", "expected a parameter name, found name 'X'"),
        ("fn (x) x", "expected '=>' or '{' and the body of the lambda, found name 'x'"),
        ("if a b", "expected '{' and the block of the 'if', found name 'b'"),
        ("if let x { x }", "expected '=' and the value to match, found '{'"),
        ("match x 1", "expected '{' and the arms of the match, found integer literal"),
        ("match x { 0 a }", "expected '=>' and the value of the arm, found name 'a'"),
        ("match x { 0 => a b => c }", "expected ',' or a line break between match arms, found name 'b'"),
        ("{ a b }", "expected a line break or ';' after the statement, found name 'b'"),
        ("actor { }", "behavior expressions are not supported by the parser yet"),
    ])
    func malformed(text: String, message: String) {
        #expect(shape(text).errors.first == message)
    }

    @Test("A suffix never starts a line")
    func suffixOnNextLine() {
        #expect(shape("f\n(1)").errors == ["expected the end of the input, found '('"])
        #expect(shape("fn (x) => x\n(1)") == ("(fn x)", ["expected the end of the input, found '('"]))
    }
}
