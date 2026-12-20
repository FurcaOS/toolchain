import Testing
@testable import FurcaSema

@Suite("Type checking: records, enums and protocols")
struct CheckerConformanceTests {
    static let shape = "protocol Shape { fn area() -> Fixnum\n fn name() -> Symbol = #shape }\n"

    @Test("Types that implement their protocols have no errors", arguments: [
        shape + "record Sq(s: Fixnum): Shape { fn area() -> Fixnum = s * s }",
        shape + "enum E: Shape { case A\n fn area() -> Fixnum = 0 }",
        "protocol Cell { on read() -> Any }\nactor C(var v: Any): Cell { on read() -> Any { v } }",
        "actor A { on ping() { } }\nactor B: A { on ping() { } }",
        "protocol P { fn f() -> Fixnum }\nprotocol Q: P { fn g() -> Fixnum }\nrecord R(x: Fixnum): Q { fn f() -> Fixnum = 0\n fn g() -> Fixnum = 1 }",
    ])
    func conforming(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Conformances are declared and complete (rules 21, 22 and 26)", arguments: [
        (shape + "record Sq(s: Fixnum): Shape",
         "the record 'Sq' does not implement the method 'area' of 'Shape' (rule 22)"),
        (shape + "record Sq(s: Fixnum): Shape { fn area(x: Fixnum) -> Fixnum = s }",
         "the record 'Sq' does not implement the method 'area' of 'Shape'; the record's 'area' has another signature (rule 22)"),
        (shape + "record Sq(s: Fixnum): Shape { fn area() -> Bool = true }",
         "the record 'Sq' does not implement the method 'area' of 'Shape'; the record's 'area' has another signature (rule 22)"),
        ("record R(x: Fixnum)\nrecord S(y: Fixnum): R", "the record 'S' conforms only to protocols, not to 'R' (rule 21)"),
        ("protocol Cell { on read() -> Any\n on write(v: Any) }\nactor C(var v: Any): Cell { on read() -> Any { v } }",
         "the actor 'C' does not implement the handler 'write' of 'Cell' (rule 22)"),
        ("protocol P { fn f() -> Fixnum }\nprotocol Q: P { fn g() -> Fixnum }\nrecord R(x: Fixnum): Q { fn g() -> Fixnum = 1 }",
         "the record 'R' does not implement the method 'f' of 'Q' (rule 22)"),
        ("actor A { on ping() { } }\nactor B: A { }", "the actor 'B' does not implement the handler 'ping' of 'A' (rule 26)"),
        ("actor A { on ping() { } }\nrecord R(x: Fixnum): A", "only an actor names an actor after the colon (rule 26)"),
    ])
    func conformances(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Conformances between actors form no cycle (rule 26)")
    func cycles() {
        #expect(analyze("actor A: B { on ping() { } }\nactor B: A { on ping() { } }").errors
                == ["the conformances of the actor 'A' form a cycle (rule 26)",
                    "the conformances of the actor 'B' form a cycle (rule 26)"])
    }

    @Test("Overloads are picked by their arguments and expected type (rule 27)")
    func overloads() {
        let f = "fn f(x: Fixnum) -> Fixnum = 1\nfn f(x: Bool) -> Fixnum = 2\n"
        #expect(analyze(f + "fn g() -> Fixnum = f(1) + f(true)").errors == [])
        #expect(analyze(f + "fn g() -> Fixnum = f(#a)").errors == ["no 'f' takes arguments of the types (Symbol)"])
        let specific = "fn f(x: Fixnum) -> Fixnum = 1\nfn f(x: Any) -> Fixnum = 2\n"
        let (model, errors) = analyze(specific + "fn g() -> Fixnum = f(1)")
        #expect(errors == [])
        let fixnumF = model.topLevel["f"]![0]
        #expect(model.targets.values.contains(fixnumF))
        let h = "fn h(x: Fixnum) -> Fixnum = 1\nfn h(x: Fixnum) -> Bool = true\n"
        #expect(analyze(h + "fn g() -> Bool = h(1)").errors == [])
        #expect(analyze(h + "fn g() { let y = h(1) }").errors
                == ["the call of 'h' is ambiguous: 2 of its overloads fit these arguments"])
        let methods = "record R(x: Fixnum) { fn m(a: Fixnum) -> Fixnum = 1\n fn m(a: Bool) -> Fixnum = 2 }\n"
        #expect(analyze(methods + "fn g(r: R) -> Fixnum = r.m(1) + r.m(true)").errors == [])
    }
}
