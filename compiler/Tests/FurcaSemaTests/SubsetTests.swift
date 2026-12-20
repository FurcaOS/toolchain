import FurcaTestSupport
import Testing
@testable import FurcaSema

@Suite("Semantic analysis: prelude and subset")
struct SubsetTests {
    @Test("The prelude declares the predefined names of grammar §4.10")
    func prelude() {
        let names = BuiltinType.allCases.map(\.rawValue)
        #expect(names == ["Any", "Bool", "Fixnum", "Char", "String", "Symbol", "Pair", "List", "Dict",
                          "Actor", "Behavior", "Requestor", "Service", "Sponsor", "Type", "Undef"])
        let (model, errors) = analyze(names.map { "type T\($0) = \($0)" }.joined(separator: "\n"))
        // Generic built-ins written without their arguments are resolved
        // but rejected by the type checker.
        #expect(errors.filter { !$0.contains("type argument") } == [])
        for name in names {
            guard let id = model.prelude[name] else {
                Issue.record("no prelude symbol for \(name)")
                continue
            }
            #expect(model[id].kind == .builtinType(BuiltinType(rawValue: name)!))
        }
    }

    @Test("A module may declare a name of the prelude again")
    func shadowingThePrelude() {
        #expect(analyze("record Type(name: String)").errors == [])
    }

    /// Scenario "Unsupported construct" (furca-semantic-analysis spec).
    @Test("An event handler is reported at its position")
    func eventHandler() {
        let text = """
            protocol Ticker { on close() }
            actor Blinker(timer: Ticker) {
                on timer.tick(n: Fixnum) { }
            }

            """
        #expect(rendered(text).hasPrefix("""
            t.furca:3:5: error: event handlers are not supported yet
                on timer.tick(n: Fixnum) { }
                ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
            """))
    }

    @Test("Every construct outside the core subset is reported", arguments: [
        ("protocol P { event tick(n: Fixnum) }", "events are not supported yet"),
        ("actor A { on f() { emit tick(1) } }", "'emit' is not supported yet"),
        ("mixin M { }", "mixins are not supported yet"),
        ("protocol P { on f() }\nactor A { on f() { } }\nprotocol Q = A { f }", "projections are not supported yet"),
        ("fn f(a: Actor) { let x = await a() }", "'await' is not supported yet"),
        ("fn f() = actor { on _ { } }", "behavior expressions are not supported yet"),
        ("actor S: Service<Fixnum, Fixnum> { on call(args: Fixnum) -> Fixnum { args } }",
         "'Service' conformances are not supported yet"),
        ("actor R: Requestor<Fixnum, Fixnum> { on request(input: Fixnum) -> Fixnum { input } }",
         "'Requestor' conformances are not supported yet"),
    ])
    func unsupported(text: String, message: String) {
        #expect(analyze(text).errors.contains(message))
    }

    @Test("A module that uses mixins reports both the declaration and the use")
    func mixinUse() {
        #expect(analyze("mixin M { }\nactor A with M { }").errors == ["mixins are not supported yet", "mixins are not supported yet"])
    }

    /// Scenario "Supported program" (furca-semantic-analysis spec).
    @Test("The module of object format §10.1 is in the subset")
    func supportedProgram() throws {
        #expect(analyze(try Fixtures.hello.text()).errors == [])
    }

    @Test("The core constructs are in the subset")
    func coreConstructs() {
        let text = """
            import { debug_key: Fixnum } from "https://ufork.org/lib/dev.asm"
            const LIMIT = 10
            type Count = Fixnum
            record P(x: Fixnum) { fn twice() -> Fixnum = 2 * x }
            enum E { case A, B }
            protocol Cell at -1 { on read() -> Any }
            export actor Counter(var count: Fixnum): Cell {
                var step = 1
                on read() -> Any { count }
                on reset() { become Counter(0) }
                on (cust is Actor, n is Fixnum) { send n to cust }
            }
            fn apply(f: fn(Fixnum) -> Fixnum, x: Fixnum) -> Fixnum = f(x)
            boot(caps) {
                let c = create Counter(0)
                for i in [1, 2] { if i == 2 { break } }
                while false { }
            }
            test "math" { assert apply(fn (x) => x, 1) == 1 }
            """
        #expect(analyze(text).errors == [])
    }
}
