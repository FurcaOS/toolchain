import Testing
@testable import FurcaSema

@Suite("Semantic analysis: constants")
struct ConstantTests {
    func value(_ text: String, fixnumBits: Int = 31) -> (ConstValue?, [String]) {
        let (model, errors) = analyze(text, fixnumBits: fixnumBits)
        return (model.topLevel["A"].flatMap { model.constantValues[$0[0]] }, errors)
    }

    @Test("Scenario: literal out of range on a 16-bit target")
    func outOfRange() {
        #expect(rendered("const LIMIT = 20000", fixnumBits: 15) == """
            t.furca:1:15: error: the literal does not fit a 15-bit fixnum (rule 10)
            const LIMIT = 20000
                          ^~~~~

            """)
        #expect(analyze("const LIMIT = 20000").errors == [])
    }

    @Test("Literals fit the fixnums of the target (rule 10)", arguments: [
        (15, "16383", true), (15, "16384", false), (15, "-16384", true), (15, "-16385", false),
        (31, "1073741823", true), (31, "1073741824", false), (31, "-1073741824", true),
        (63, "4611686018427387903", true), (63, "4611686018427387904", false),
        (15, "'x'", true), (15, "'\\u{1F600}'", false),
    ])
    func widths(_ bits: Int, _ literal: String, _ fits: Bool) {
        let errors = analyze("fn f() -> Fixnum = \(literal)", fixnumBits: bits).errors
        #expect(errors == (fits ? [] : ["the literal does not fit a \(bits)-bit fixnum (rule 10)"]))
    }

    @Test("Constants are evaluated when the module is compiled (rule 2)")
    func evaluation() {
        #expect(value("const A = -16384", fixnumBits: 15).0 == .fixnum(-16384))
        #expect(value("const A = [1, 2, #a]").0 == .list([.fixnum(1), .fixnum(2), .symbol("a")], rest: nil))
        #expect(value("const A = [#a: 1]").0 == .dict([.symbol("a")], [.fixnum(1)]))
        #expect(value("const A = (\"hi\", true, undef, [])").0
                == .tuple([.string(["h", "i"]), .bool(true), .undef, .nil]))
        #expect(value("const A = -B\nconst B = 3").0 == .fixnum(-3))
    }

    @Test("Records, enum cases and references are constants")
    func references() {
        let (model, errors) = analyze("record P(x: Fixnum, y: Fixnum = 2)\nenum E { case X, Y(v: Fixnum) }\nfn f() = 1\n"
                                      + "const A = (P(1), E.X, E.Y(3), f, B)\nconst B = 4")
        #expect(errors == [])
        let id = { (name: String) in model.topLevel[name]![0] }
        let x = model.members(of: id("E"), named: "X")[0]
        let y = model.members(of: id("E"), named: "Y")[0]
        #expect(model.constantValues[id("A")] == .tuple([
            .record(id("P"), [.fixnum(1), .fixnum(2)]), .reference(x), .record(y, [.fixnum(3)]),
            .reference(id("f")), .reference(id("B")),
        ]))
        #expect(model.constantValues[id("B")] == .fixnum(4))
    }

    @Test("Other expressions are not constants", arguments: ["1 + 2", "f()", "if true { 1 } else { 2 }"])
    func notConstant(_ expression: String) {
        #expect(value("fn f() = 1\nconst A = \(expression)").1 == [
            "the value of a constant is known when the module is compiled: literals, collections and records of "
                + "constants, and references to constants, functions and behaviors (rule 2)",
        ])
    }

    @Test("A constant that refers to itself is reported once")
    func selfReference() {
        #expect(value("const A = A").1 == ["the constant 'A' refers to itself"])
    }
}
