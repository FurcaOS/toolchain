import FurcaDriver
import FurcaIR
import FurcaSema
import FurcaSyntax
import Testing
import UForkELF

@Suite("Interfaces: reading")
struct InterfaceReaderTests {
    static let library = """
    export fn twice(x: Fixnum) -> Fixnum { x * 2 }
    export record P(a: Fixnum) {
        fn get() -> Fixnum = a
    }
    export protocol Greeter { on greet(name: Fixnum) }
    export actor Echo: Greeter {
        var count = 0
        on greet(name: Fixnum) { count = count + 1 }
    }
    """

    private func compiledLibrary() throws -> [UInt8] {
        let file = SourceFile(name: "values.furca", text: Self.library)
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, diagnostics: &diagnostics)
        var options = ObjectOptions(moduleName: "lib.values", format: .word32, profile: .debug, source: Self.library)
        options.interface = InterfacePrinter.interface(of: module, file: file)
        return try ObjectWriter.write(lowerModule(Self.library), options: options)
    }

    @Test("interface text parses with bodies omitted")
    func parsesWithoutBodies() throws {
        let (_, interface) = try InterfaceReader.interface(ofObject: try compiledLibrary())
        var diagnostics = DiagnosticEngine()
        let imported = InterfaceReader.importedModule(name: "lib.values", interface: interface, nodeIDBase: 1 << 24,
                                                      diagnostics: &diagnostics)
        #expect(diagnostics.diagnostics.isEmpty, "\(diagnostics.diagnostics.map(\.message))\n\(interface.text)")
        #expect(imported.module.items.count == 4)
        // Without the mode, the same text is an error.
        var strict = DiagnosticEngine()
        _ = Parser.parse(SourceFile(name: "i", text: interface.text), diagnostics: &strict)
        #expect(!strict.diagnostics.isEmpty)
    }

    @Test("a module imports from a compiled module through its interface")
    func importFromCompiledModule() throws {
        let (_, interface) = try InterfaceReader.interface(ofObject: try compiledLibrary())
        var diagnostics = DiagnosticEngine()
        let imported = InterfaceReader.importedModule(name: "lib.values", interface: interface, nodeIDBase: 1 << 24,
                                                      diagnostics: &diagnostics)
        let source = """
        import { twice, P, Greeter } from lib.values
        export fn four() -> Fixnum { twice(P(2).get()) }
        export fn hello(g: Greeter) { }
        """
        let file = SourceFile(name: "user.furca", text: source)
        let module = Parser.parse(file, diagnostics: &diagnostics)
        let model = Sema.analyze(module, file: file, imports: ["lib.values": imported], diagnostics: &diagnostics)
        #expect(diagnostics.diagnostics.filter { $0.severity == .error }.map(\.message) == [])
        let ir = Lowering.lower(module, model: model, file: file)
        let obj = try ELFFile(bytes: ObjectWriter.write(ir, options: ObjectOptions(moduleName: "user", format: .word32,
                                                                                   profile: .debug, source: source)))
        #expect(obj.symbols.contains { $0.name == "lib.values::twice" && $0.sectionIndex == ELF.shnUNDEF })
    }

    @Test("a tampered interface is rejected")
    func badHash() throws {
        var bytes = try compiledLibrary()
        let file = try ELFFile(bytes: bytes)
        let section = try #require(file.section(named: ".furca.interface"))
        bytes[Int(section.offset) + 40] ^= 0x20
        #expect(throws: InterfaceReader.ReadError.badHash) { try InterfaceReader.interface(ofObject: bytes) }
    }
}
