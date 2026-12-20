import FurcaDriver
import FurcaSyntax
import FurcaTestSupport
import Testing
import UForkELF

@Suite("Interfaces")
struct InterfaceTests {
    private func interface(_ text: String) -> ObjectInterface {
        let file = SourceFile(name: "m.furca", text: text)
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, diagnostics: &diagnostics)
        return InterfacePrinter.interface(of: module, file: file)
    }

    static let base = """
    export fn twice(x: Fixnum) -> Fixnum { x * 2 }
    fn helper() -> Fixnum { 1 }
    export record P(a: Fixnum) {
        fn get() -> Fixnum = a
    }
    export protocol Greeter { on greet(name: Fixnum) }
    """

    @Test("the interface has signatures without bodies")
    func signatures() {
        let i = interface(Self.base)
        #expect(i.text == """
            export fn twice ( x : Fixnum ) -> Fixnum
            export record P ( a : Fixnum ) {
            fn get ( ) -> Fixnum
            }
            export protocol Greeter { on greet ( name : Fixnum ) }

            """)
        #expect(i.hidden.isEmpty)
        #expect(!i.text.contains("helper"))
    }

    @Test("bodies, private declarations, comments and layout leave the hash alone")
    func stableHash() {
        let changed = """
        // A comment.
        export fn twice(x: Fixnum) -> Fixnum {
            x + x
        }
        fn helper() -> Fixnum { 2 }
        fn another() -> Fixnum { 3 }
        export record P(a: Fixnum) {
            fn get() -> Fixnum = a + 0
        }
        export protocol Greeter { on greet(name: Fixnum) }
        """
        #expect(interface(Self.base).hash() == interface(changed).hash())
    }

    @Test("a changed signature changes the hash")
    func changedHash() {
        let changed = Self.base.replacingOccurrences(of: "twice(x: Fixnum)", with: "twice(x: Fixnum, y: Fixnum)")
        #expect(interface(Self.base).hash() != interface(changed).hash())
    }

    @Test("mixin bodies are verbatim, with their origins and the private names they use")
    func mixins() {
        let text = """
        fn helper() -> Fixnum { 1 }
        export mixin Counting {
            var n = 0
            on bump() { n = n + helper() }
        }
        """
        let i = interface(text)
        #expect(i.hidden == ["helper"])
        #expect(i.text.contains("fn helper ( ) -> Fixnum\n"))
        #expect(i.text.contains("n = n + helper ( )"))
        #expect(i.origins.count == 1)
        let origin = i.origins[0]
        let scalars = Array(i.text.unicodeScalars)
        #expect(String(String.UnicodeScalarView(scalars[origin.start..<(origin.start + 5)])) == "mixin")
        let source = Array(text.unicodeScalars)
        #expect(String(String.UnicodeScalarView(source[origin.sourceStart..<(origin.sourceStart + 14)])) == "mixin Counting")
    }

    @Test("a program with only boot has an empty interface")
    func empty() throws {
        #expect(interface(try Fixtures.hello.text()) == ObjectInterface())
    }

    @Test("the object carries the interface and its hash")
    func section() throws {
        let i = interface(Self.base)
        let file = try object(Self.base, module: "m") { $0.interface = i }
        let data = try #require(file.section(named: ".furca.interface")).data
        #expect(Array(data.prefix(32)) == i.hash())
        var r = FieldReader(order: .little, bytes: Array(data.dropFirst(32)))
        #expect(try r.str() == i.text)
    }
}
