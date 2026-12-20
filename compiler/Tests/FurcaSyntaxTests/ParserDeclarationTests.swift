import Testing
@testable import FurcaSyntax

@Suite("Parser: functions, records and enums", .timeLimit(.minutes(1)))
struct ParserDeclarationTests {
    @Test("A function with an = body")
    func expressionBody() {
        let (dump, errors) = parse("fn square(n: Fixnum) = n * n")
        #expect(errors == [])
        #expect(dump == """
            Module 0..<28
              items:
                - TopItem
                  decl: Decl.fn 0..<28
                    FnDecl 0..<28
                      name: square @3..<9
                      params:
                        - Param 10..<19
                          binding: plain
                          name: n @10..<11
                          type: TypeExpr.named 13..<19
                            NamedType 13..<19
                              name: Fixnum @13..<19
                      body: expr
                        Expr.binary 23..<28
                          '*'
                          Expr.name 23..<24 n
                          Expr.name 27..<28 n

            """)
    }

    @Test("A generic function with bounds, a return type and a block body")
    func genericFunction() {
        let (dump, errors) = parse("fn max<T: Ord & Hash>(a: T, b: T) -> T { if a > b { a } else { b } }")
        #expect(errors == [])
        #expect(dump.contains("""
                      typeParams:
                        - TypeParam 7..<20
                          name: T @7..<8
                          bounds:
                            - NamedType 10..<13
                              name: Ord @10..<13
                            - NamedType 16..<20
                              name: Hash @16..<20
            """))
        #expect(dump.contains("""
                      returnType: TypeExpr.named 37..<38
                        NamedType 37..<38
                          name: T @37..<38
                      body: block
                        Block 39..<68
            """))
    }

    @Test("Parameters with defaults and a trailing comma")
    func defaults() {
        let (dump, errors) = parse("fn clamp(v: Fixnum, low: Fixnum = 0, high: Fixnum = 10,) = v")
        #expect(errors == [])
        #expect(dump.contains("defaultValue: Expr.literal 34..<35 0"))
        #expect(dump.contains("defaultValue: Expr.literal 52..<54 10"))
    }

    @Test("A record with fields, conformances and methods")
    func record() {
        let (dump, errors) = parse("record Point(x: Fixnum, y: Fixnum = 0): Hash, Eq {\n  fn norm() -> Fixnum = x * x + y * y\n}")
        #expect(errors == [])
        #expect(dump.hasPrefix("""
            Module 0..<90
              items:
                - TopItem
                  decl: Decl.record 0..<90
                    name: Point @7..<12
                    fields:
                      - Param 13..<22
            """))
        #expect(dump.contains("""
                    conformances:
                      - NamedType 40..<44
                        name: Hash @40..<44
                      - NamedType 46..<48
                        name: Eq @46..<48
                    methods:
                      - FnDecl 53..<88
                        name: norm @56..<60
            """))
    }

    @Test("A record without fields differs from one with an empty field list")
    func recordWithoutFields() {
        #expect(parse("record Empty").dump == """
            Module 0..<12
              items:
                - TopItem
                  decl: Decl.record 0..<12
                    name: Empty @7..<12

            """)
        #expect(parse("record Unit()").dump.contains("fields:"))
    }

    @Test("An enum with cases, fields, type parameters and methods")
    func enumDecl() {
        let text = "enum Shape<T>: HasArea {\n  case Circle(r: Fixnum), Square(side: Fixnum)\n  case Empty\n  fn area() -> Fixnum = 0\n}"
        let (dump, errors) = parse(text)
        #expect(errors == [])
        #expect(dump.contains("""
                    cases:
                      - EnumCase 32..<49
                        name: Circle @32..<38
            """))
        #expect(dump.contains("""
                      - EnumCase 79..<84
                        name: Empty @79..<84
                    methods:
                      - FnDecl 87..<110
                        name: area @90..<94
            """))
    }

    @Test("The grammar examples' functions, records and enums parse", arguments: [
        "fn fib(n: Fixnum) -> Fixnum {\n  if n < 2 { n } else { fib(n - 1) + fib(n - 2) }\n}",
        "record Pair<A, B>(first: A, second: B)",
        "enum Option<T> { case Some(value: T); case None }",
        "fn compose<A, B, C>(f: fn(B) -> C, g: fn(A) -> B) -> fn(A) -> C = fn (x) => f(g(x))",
    ])
    func examples(text: String) {
        #expect(parse(text).errors == [])
    }

    @Test("Malformed declarations", arguments: [
        ("fn f(", "expected ',' or ')', found end of file"),
        ("fn 1() = 1", "expected the name of the function, found integer literal"),
        ("fn f 1", "expected '(' and the parameters of the function, found integer literal"),
        ("fn f() 1", "expected '{' or '=' and the body of the function, found integer literal"),
        ("record 1", "expected the name of the record, found integer literal"),
        ("record P { const x = 1 }", "expected a method; a record body holds only functions, found keyword 'const'"),
        ("enum E X", "expected '{' and the cases of the enum, found name 'X'"),
        ("enum E { X }", "a case starts with 'case', as in 'case X'"),
        ("enum E { case 1 }", "expected the name of a case, found integer literal"),
    ])
    func malformed(text: String, message: String) {
        #expect(parse(text).errors.first == message)
    }

    @Test("An error in one member does not hide the next")
    func memberRecovery() {
        let (dump, errors) = parse("record P {\n  fn a( = 1\n  fn b() = 2\n}\nconst c = 3")
        #expect(errors == ["expected a parameter name, found '='"])
        #expect(dump.contains("name: b"))
        #expect(dump.contains("Decl.const"))
    }
}
