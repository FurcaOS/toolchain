import FurcaTestSupport
import Testing
@testable import FurcaSema

@Suite("Type checking: expressions")
struct CheckerExpressionTests {
    @Test("Well-typed expressions have no errors", arguments: [
        "fn f() -> Fixnum = 1 + 2 * 3",
        "fn f() -> Bool = 1 < 2 && !false",
        "fn f(x: Any) -> Bool = x == 1 || x is Fixnum",
        "fn f() -> Symbol = #a",
        "fn f() -> String = \"hi\"",
        "fn f() -> Char = 'a'",
        "fn f() = undef",
        "fn f() -> (Fixnum, Bool) = (1, true)",
        "fn f(x: Any) -> Fixnum = if x is Fixnum { x } else { 0 }",
        "fn f(x: Fixnum?) -> Fixnum = if x != undef { x } else { 0 }",
    ])
    func wellTyped(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Operators take operands of their types", arguments: [
        ("fn f() -> Fixnum = 1 + true", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("fn f() -> Fixnum = -true", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("fn f() -> Bool = !1", "cannot use a value of type 'Fixnum' where 'Bool' is expected"),
        ("fn f() -> Bool = 1 == true", "a value of type 'Fixnum' is never equal to a value of type 'Bool'"),
        ("fn f() -> Fixnum = #a", "cannot use a value of type 'Symbol' where 'Fixnum' is expected"),
    ])
    func operators(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("The literals and names have their types")
    func literalTypes() {
        let (model, errors) = analyze("const A = 1\nconst B = #b\nconst C = \"c\"\nconst D = true\nconst E = A")
        #expect(errors == [])
        let types = ["A", "B", "C", "D", "E"].map { model.symbolTypes[model.topLevel[$0]![0]] }
        #expect(types == [.fixnum, .symbol, .string, .bool, .fixnum])
    }

    @Test("Calls take positional and named arguments")
    func calls() {
        let g = "fn g(a: Fixnum, b: Bool = true) -> Fixnum = a\n"
        #expect(analyze(g + "fn f() -> Fixnum = g(1) + g(a: 2, b: false) + g(b: true, a: 3)").errors == [])
        #expect(analyze(g + "fn f() -> Fixnum = g(true)").errors
                == ["cannot use a value of type 'Bool' where 'Fixnum' is expected"])
        #expect(analyze(g + "fn f() -> Fixnum = g()").errors == ["missing the argument 'a'"])
        #expect(analyze(g + "fn f() -> Fixnum = g(1, true, 2)").errors == ["too many arguments: 2 expected"])
        #expect(analyze(g + "fn f() -> Fixnum = g(c: 1)").errors
                == ["there is no parameter 'c'", "missing the argument 'a'"])
    }

    @Test("Named arguments are put in the order of the parameters")
    func argumentOrder() throws {
        let (model, errors) = analyze("fn g(a: Fixnum, b: Bool) -> Fixnum = a\nfn f() -> Fixnum = g(b: true, a: 3)")
        #expect(errors == [])
        #expect(model.argumentOrder.values.contains([1, 0]))
    }

    @Test("Collections, indexing and member access")
    func collections() {
        #expect(analyze("fn f() -> List<Fixnum> = [1, 2, 3]").errors == [])
        #expect(analyze("fn f() -> List<Fixnum> = [1, true]").errors
                == ["cannot use a value of type 'Bool' where 'Fixnum' is expected"])
        #expect(analyze("fn f() -> Dict<Symbol, Fixnum> = [#a: 1, #b: 2]").errors == [])
        #expect(analyze("fn f(xs: List<Fixnum>) -> Fixnum = xs[0]").errors == [])
        #expect(analyze("fn f(d: Dict<Symbol, Fixnum>) -> Fixnum? = d[#a]").errors == [])
        #expect(analyze("fn f(d: Dict<Symbol, Fixnum>) -> Fixnum = d[#a]").errors
                == ["a value of type 'Fixnum?' may be undef; test it before it is used as 'Fixnum'"])
        #expect(analyze("fn f(d: Dict<Symbol, Fixnum>) -> Fixnum? = d[1]").errors
                == ["cannot use a value of type 'Fixnum' where 'Symbol' is expected"])
        let record = "record P(x: Fixnum, y: Fixnum) { fn sum() -> Fixnum = x + y }\n"
        #expect(analyze(record + "fn f(p: P) -> Fixnum = p.x + p.sum()").errors == [])
        #expect(analyze(record + "fn f(p: P) -> Fixnum = p.z").errors == ["the record 'P' has no field 'z'"])
    }

    @Test("Scenario: use of Any")
    func useOfAny() {
        let text = "fn double(n: Fixnum) -> Fixnum = 2 * n\nfn f(x: Any) -> Fixnum = double(x)"
        #expect(rendered(text) == """
            t.furca:2:33: error: a value of type 'Any' must be narrowed with 'is' before it is used as 'Fixnum'
            fn f(x: Any) -> Fixnum = double(x)
                                            ^

            """)
        #expect(analyze("fn f(x: Any) -> Fixnum = if x is Fixnum { x + 1 } else { 0 }").errors == [])
    }

    @Test("The module of object format §10.1 checks")
    func hello() throws {
        #expect(analyze(try Fixtures.hello.text()).errors == [])
    }
}
