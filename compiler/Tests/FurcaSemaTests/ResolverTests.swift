import FurcaSyntax
import FurcaTestSupport
import Testing
@testable import FurcaSema

/// The fixtures of grammar §8 as imported modules, each with a node ID
/// base of its own.
func fixtureImports() throws -> [String: ImportedModule] {
    var imports: [String: ImportedModule] = [:]
    for (index, name) in ["examples.fib", "std.build"].enumerated() {
        let file = SourceFile(name: name, text: try Fixtures.named(name).text())
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, nodeIDBase: UInt32(index + 1) << 24, diagnostics: &diagnostics)
        imports[name] = ImportedModule(name: name, module: module, file: file)
    }
    return imports
}

@Suite("Semantic analysis: names")
struct ResolverTests {
    /// Scenario "Undeclared name" (furca-semantic-analysis spec).
    @Test("An undeclared name is reported at its position")
    func undeclaredName() {
        #expect(rendered("fn next() -> Fixnum {\n    count + 1\n}\n") == """
            t.furca:2:5: error: cannot find the name 'count' in scope
                count + 1
                ^~~~~

            """)
        #expect(analyze("const x: Fixnumm = 1").errors == ["cannot find the type 'Fixnumm' in scope"])
        #expect(analyze("const X = 1\nconst y: X = 2").errors == ["'X' is not a type"])
    }

    /// Scenario "Wrong case" (furca-semantic-analysis spec).
    @Test("A record name must be an UpperId (rule 1)")
    func wrongCase() {
        #expect(rendered("record point(x: Fixnum)\n") == """
            t.furca:1:8: error: a record name must be an UpperId, starting with an uppercase letter
            record point(x: Fixnum)
                   ^~~~~

            """)
    }

    @Test("Every kind of declaration has its case (rule 1)", arguments: [
        ("fn Square(n: Fixnum) = n", "a function name must be a LowerId, starting with a lowercase letter or '_'"),
        ("fn f(N: Fixnum) = N", "a parameter name must be a LowerId, starting with a lowercase letter or '_'"),
        ("enum E { case red }", "an enum case name must be an UpperId, starting with an uppercase letter"),
        ("protocol cell { }", "a protocol name must be an UpperId, starting with an uppercase letter"),
        ("actor counter { }", "an actor name must be an UpperId, starting with an uppercase letter"),
        ("actor A { var Count = 0 }", "a field name must be a LowerId, starting with a lowercase letter or '_'"),
        ("fn f() { var X = 1; X }", "a variable name must be a LowerId, starting with a lowercase letter or '_'"),
        ("type pair = Fixnum", "a type name must be an UpperId, starting with an uppercase letter"),
        ("fn f<t>(x: Fixnum) = x", "a type parameter name must be an UpperId, starting with an uppercase letter"),
    ])
    func caseRule(text: String, message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Constants may use either case, and quoted names any spelling")
    func caseExceptions() {
        #expect(analyze("const E_OK = 0\nconst limit = 10\nfn `Odd`(n: Fixnum) = n").errors == [])
    }

    @Test("A name is declared once per scope (rule 9)", arguments: [
        ("const a = 1\nconst a = 2", "'a' is declared twice in this scope"),
        ("fn f(x: Fixnum, x: Fixnum) = x", "'x' is declared twice in this scope"),
        ("fn f() { let (x, x) = (1, 2); x }", "'x' is declared twice in this scope"),
        ("record R(a: Fixnum)\nactor R { }", "'R' is declared twice in this scope"),
    ])
    func declaredTwice(text: String, message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Functions of one name form an overload set, and inner scopes shadow")
    func overloadsAndShadowing() {
        let (model, errors) = analyze("fn f(a: Fixnum) = a\nfn f(a: Fixnum, b: Fixnum) = a\nfn g(x: Fixnum) { let x = x + 1; x }")
        #expect(errors == [])
        #expect(model.topLevel["f"]?.count == 2)
    }

    @Test("A let binds after its value, and names refer to their declarations")
    func references() {
        let text = "fn g(x: Fixnum) -> Fixnum { let x = x + 1\n x }"
        let file = SourceFile(name: "t.furca", text: text)
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, diagnostics: &diagnostics)
        let model = Sema.analyze(module, file: file, diagnostics: &diagnostics)
        #expect(diagnostics.diagnostics.isEmpty)
        // The two uses of `x`: the parameter in the value, the local after.
        let uses = model.references.filter { model[$0.value[0]].name == "x" }
            .sorted { $0.key < $1.key }.map { model[$0.value[0]].kind }
        #expect(uses == [.parameter, .local])
    }

    @Test("Closures record the local names they copy (rule 7)")
    func captures() {
        let (model, errors) = analyze("fn f(x: Fixnum, y: Fixnum) {\n let g = fn (z: Fixnum) => x + z\n let b = actor { on _ { y } }\n}")
        #expect(errors == ["behavior expressions are not supported yet"])
        let captured = model.captures.values.filter { !$0.isEmpty }.map { $0.map { model[$0].name } }.sorted { $0[0] < $1[0] }
        #expect(captured == [["x"], ["y"]])
    }

    @Test("The alternatives of an or-pattern bind the same names (rule 8)")
    func orPatterns() {
        #expect(analyze("fn f(p: Any) = match p { (x, 1) | (1, x) => x, _ => 0 }").errors == [])
        #expect(analyze("fn f(p: Any) = match p { (x, 1) | (1, y) => 0, _ => 0 }").errors
                == ["the alternatives of an or-pattern bind the same names; 'x' is not bound in all of them"])
    }

    @Test("The members of a record, enum and actor are in scope in their methods and handlers")
    func memberScopes() {
        let text = """
            record P(x: Fixnum) { fn twice() -> Fixnum = 2 * x }
            enum Light { case Red, Green\n fn next() -> Light = match self { Red => Green, Green => Red } }
            actor C(var count: Fixnum) { var step = 1\n on bump() { count += step } }
            mixin M { var handled = 0 }
            actor D with M { on h() { handled += 1 } }
            """
        #expect(analyze(text).errors.filter { !$0.hasSuffix("not supported yet") } == [])
    }

    @Test("Every example of grammar §8 resolves", arguments: Fixtures.all)
    func grammarExamples(_ fixture: Fixture) throws {
        let errors = analyze(try fixture.text(), imports: try fixtureImports()).errors
        #expect(errors.filter { !$0.hasSuffix("not supported yet") } == [])
    }

    @Test("An import of a module that is not on the search path is reported")
    func missingModule() {
        #expect(analyze("import { Fib } from examples.fib").errors
                == ["cannot find the module 'examples.fib' on the import search path"])
        #expect(analyze("import { Nope } from examples.fib", imports: (try? fixtureImports()) ?? [:]).errors
                == ["the module 'examples.fib' exports no 'Nope'"])
    }
}
