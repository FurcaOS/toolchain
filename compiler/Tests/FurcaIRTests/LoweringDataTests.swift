import Testing
@testable import FurcaIR

@Suite("Lowering: data")
struct LoweringDataTests {
    @Test("Scenario: record type")
    func recordType() {
        let (module, errors) = lower("record Point(x: Fixnum, y: Fixnum)\nfn make(a: Fixnum) -> Point = Point(a, 2)")
        #expect(errors == [])
        #expect(module.definition(named: "Point")?.value == .type(.custom(arity: 2)))
        let ops = module.instructions.map(\.op)
        // y, then x on top of it, then the type: a quad of three.
        #expect(ops.prefix(5) == [.pick(2), .push(.fixnum(2)), .roll(2), .push(.ref(IRRef(name: "Point"))), .quad(3)])
    }

    @Test("Scenario: record with more than three fields")
    func fiveFields() {
        let text = "record R(a: Fixnum, b: Fixnum, c: Fixnum, d: Fixnum, e: Fixnum)\nconst X = R(1, 2, 3, 4, 5)\n"
            + "fn gd(r: R) -> Fixnum = r.d"
        let (module, errors) = lower(text)
        #expect(errors == [])
        #expect(module.definition(named: "R")?.value == .type(.custom(arity: 3)))
        #expect(module.definition(named: "X")?.value
                == .quad(t: .ref(IRRef(name: "R")), fields: [.fixnum(1), .fixnum(2), .list([.fixnum(3), .fixnum(4), .fixnum(5)])]))
        // The field d: Z, then its second element.
        let ops = module.instructions.map(\.op)
        #expect(ops.contains(.quad(-4)))
        #expect(ops.contains(.nth(2)))
    }

    @Test("Scenario: string literal")
    func string() {
        let (module, errors) = lower("fn s() -> String = \"hi\"")
        #expect(errors == [])
        #expect(module.instructions[0].op == .push(.pair(.fixnum(104), .pair(.fixnum(105), .nil))))
    }

    @Test("Constants become definitions")
    func constants() {
        #expect(dump("const S = #hello\nconst T = (1, true, undef)\nconst L = [1, 2]\nconst D = [#a: 1, #b: 2]\nconst N = -5")
                == """
                define S = atom(hello)
                define T = (1, #t, #?)
                define L = [1, 2]
                define D = {atom(a): 1, atom(b): 2}
                define N = -5

                """)
    }

    @Test("Tuples, lists and dicts are built at run time")
    func collections() {
        #expect(dump("fn f(a: Fixnum, b: Fixnum) -> (Fixnum, Fixnum) = (a, b)") == """
            define f = @i0
            i0 [3] pick 3 → i1
            i1 [4] pick 3 → i2
            i2 [5] roll 2 → i3
            i3 [5] pair 1 → i4
            i4 [4] roll -4 → i5
            i5 [4] roll -3 → i6
            i6 [4] drop 2 → i7
            i7 [2] jump

            """)
        let list = lower("fn g(a: Fixnum) -> List<Fixnum> = [a, 2]").module.instructions.map(\.op)
        #expect(list.prefix(7) == [.pick(2), .push(.fixnum(2)), .push(.nil), .roll(2), .pair(1), .roll(2), .pair(1)])
        let dict = lower("fn h(a: Fixnum) -> Dict<Symbol, Fixnum> = [#k: a]").module.instructions.map(\.op)
        #expect(dict.prefix(4) == [.push(.nil), .push(.atom("k")), .pick(4), .dict(.set)])
    }

    @Test("Enum cases are custom types; a case without fields is one value")
    func enums() {
        #expect(dump("enum E { case A, B(v: Fixnum) }\nfn f() -> E = E.A\nfn g() -> E = E.B(3)") == """
            define E.A.type = type/0
            define E.A = quad(E.A.type)
            define E.B.type = type/1
            define f = @i0
            define g = @i3
            i0 [1] push E.A → i1
            i1 [2] roll -2 → i2
            i2 [2] jump
            i3 [1] push 3 → i4
            i4 [2] push E.B.type → i5
            i5 [3] quad 2 → i6
            i6 [2] roll -2 → i7
            i7 [2] jump

            """)
    }
}
