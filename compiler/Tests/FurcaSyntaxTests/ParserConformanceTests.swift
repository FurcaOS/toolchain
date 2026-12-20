import FurcaTestSupport
import Testing
@testable import FurcaSyntax

@Suite("Parser: recovery and conformance", .timeLimit(.minutes(1)))
struct ParserConformanceTests {
    // MARK: Recovery

    /// Scenario "Two independent errors" (furca-parsing spec). That no
    /// output is written is the driver's part (group 44).
    @Test("Errors in two functions are both reported")
    func twoIndependentErrors() {
        let text = "fn a() {\n  let = 1\n}\n\nfn b() {\n  f(1 2)\n}\n"
        let file = SourceFile(name: "two.furca", text: text)
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, diagnostics: &diagnostics)
        #expect(diagnostics.rendered(files: [file]) == """
            two.furca:2:7: error: expected a pattern, found '='
              let = 1
                  ^
            two.furca:6:7: error: expected ',' or ')', found integer literal
              f(1 2)
                  ^

            """)
        #expect(module.items.count == 2)
    }

    @Test("Recovery resumes at the next statement or declaration", arguments: [
        ("fn a() {\n  let = 1\n  let y = 2\n  if y { let = 3 }\n  y\n}\nconst k = )\nfn c() = 1", 3, ["a", "c"]),
        ("fn a() {\n  let x = [1, 2\n  return x\n}\nfn b() = 2", 1, ["a", "b"]),
        ("actor A {\n  on f() { send to }\n  on g() { 1 }\n}\nfn h() = 1", 2, ["h"]),
        ("record P(x: ) { fn m() = 1 }\nfn q() = 2", 1, ["q"]),
        ("import { a b } from x\nfn q() = 2", 1, ["q"]),
    ])
    func recovery(text: String, errorCount: Int, functions: [String]) {
        let (dump, errors) = parse(text)
        #expect(errors.count == errorCount)
        for function in functions {
            #expect(dump.contains("FnDecl") && dump.contains("name: \(function) @"))
        }
    }

    @Test("An unclosed block reports its end once")
    func unclosedBlock() {
        #expect(parse("fn a() { if x { }\nfn b() = 2").errors == ["expected '}', found end of file"])
    }

    // MARK: Positions

    /// Scenario "Positions in code points" (furca-parsing spec).
    @Test("Positions count code points, not bytes")
    func positionsInCodePoints() {
        let (dump, errors) = parse("const s = \"é\"; const t = 1")
        #expect(errors == [])
        // "é" is two bytes in UTF-8 but one code point: `const` starts
        // at 15, after `"é"` (10..<13) and `; `.
        #expect(dump.contains("decl: Decl.const 15..<26"))
        #expect(dump.contains("Expr.literal 25..<26 1"))
    }

    // MARK: Conformance (grammar §8)

    /// Scenario "Grammar examples" (furca-parsing spec).
    @Test("Every example of grammar §8 parses without a diagnostic", arguments: Fixtures.all)
    func grammarExamples(_ fixture: Fixture) throws {
        let (dump, errors) = parse(try fixture.text())
        #expect(errors == [])
        #expect(!dump.contains(".error"))
        #expect(dump.contains("items:"))
    }
}
