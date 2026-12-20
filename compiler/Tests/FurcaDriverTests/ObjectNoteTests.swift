import Crypto
import FurcaDriver
import FurcaSyntax
import FurcaTestSupport
import Testing
import UForkELF

@Suite("Objects: notes and imports")
struct ObjectNoteTests {
    @Test("the module note names profile, module, language, producer and source digest")
    func moduleNote() throws {
        let source = try Fixtures.hello.text()
        for profile in BuildProfile.allCases {
            let file = try object(source, profile: profile)
            let section = try #require(file.section(named: ".note.furca"))
            #expect(section.type == ELF.shtNOTE)
            let note = try #require(try file.notes(section).first)
            #expect(note.owner == "Furca" && note.type == UFork.ntModule)
            var r = FieldReader(order: .little, bytes: note.descriptor)
            #expect(try r.u8() == (profile == .debug ? 0 : 1))
            #expect(try r.str() == "examples.hello")
            #expect(try r.str() == "furca")
            #expect(try r.str() == "furca 0.1.0")
            #expect(try r.raw(32) == Array(SHA256.hash(data: Array(source.utf8))))
            #expect(r.atEnd)
        }
    }

    @Test("an import from assembly is typed, and the object records the type")
    func importFromAssembly() throws {
        let source = try Fixtures.hello.text()
        let parsed = SourceFile(name: "hello.furca", text: source)
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(parsed, diagnostics: &diagnostics)
        let typed = ObjectOptions.typedImports(of: module, file: parsed)
        let file = try object(source) { $0.typedImports = typed }
        let section = try #require(file.section(named: ".furca.imports"))
        #expect(section.type == UFork.shtImports)
        var r = FieldReader(order: .little, bytes: section.data)
        #expect(try r.uleb() == 1)
        #expect(try r.str() == "https://ufork.org/lib/dev.asm")
        #expect(try r.u8() == 1)
        #expect(try r.raw(32) == [UInt8](repeating: 0, count: 32))
        #expect(try r.uleb() == 1)
        #expect(try r.str() == "https://ufork.org/lib/dev.asm::debug_key")
        #expect(try r.str() == "Fixnum")
        #expect(try r.uleb() == 0)
        #expect(r.atEnd)
        let symbol = try #require(file.symbols.first { $0.name == "https://ufork.org/lib/dev.asm::debug_key" })
        #expect(symbol.sectionIndex == ELF.shnUNDEF && symbol.binding == ELF.stbGLOBAL)
    }
}
