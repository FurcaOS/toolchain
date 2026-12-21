import Testing
@testable import FurcaLink
import UForkELF

@Suite("reading objects")
struct LinkObjectTests {
    @Test("the hello object: note, imports, sections, symbols, relocations and groups")
    func hello() throws {
        let build = try scratchDirectory("read-hello")
        let o = try readObject(try compileHello(into: build))
        #expect(o.format == .word64)
        #expect(o.module == "examples.hello")
        #expect(o.note.language == "furca")
        #expect(o.note.profile == 0)
        #expect(o.imports.map(\.name) == ["ufork.dev"])
        #expect(o.imports[0].isSrc == false)
        let dev = try readObject(build + "/ufork/dev.o")
        #expect(o.imports[0].interfaceHash == dev.interfaceHash)
        #expect(o.aliases.isEmpty)

        let boot = try #require(o.file.symbols.first { $0.name == "examples.hello::boot" })
        let text = try #require(o.section(of: boot))
        #expect(o.file.sections[text].name == ".text.boot")
        #expect(o.isQuadSection(text))
        let relocations = try #require(o.relocations[text])
        #expect(relocations.allSatisfy { $0.type == UForkRelocation.value64.rawValue })
        let targets = Set(relocations.map { o.file.symbols[$0.symbol].name })
        #expect(targets.contains("ufork.dev::debug_key"))
        #expect(targets.contains("#hello"))

        #expect(Set(o.groups.map(\.signature)) == ["#hello", "#pattern", "#:symbol_t"])
        for g in o.groups {
            #expect(g.flags == ELF.grpCOMDAT)
            #expect(g.members.allSatisfy { o.file.sections[$0].flags & ELF.shfGROUP != 0 })
        }
    }

    @Test("constants of ufork.dev are absolute symbols")
    func dev() throws {
        let build = try scratchDirectory("read-dev")
        _ = try compileHello(into: build)
        let dev = try readObject(build + "/ufork/dev.o")
        #expect(dev.module == "ufork.dev")
        let key = try #require(dev.file.symbols.first { $0.name == "ufork.dev::fs_key" })
        #expect(key.sectionIndex == ELF.shnABS)
        #expect(key.value == 0x8000_0000_0000_0067)  // the fixnum 103
    }

    @Test("files that are not uFork objects")
    func rejected() {
        #expect(throws: LinkError.self) { try LinkObject(path: "x", bytes: [1, 2, 3]) }
        var elf = ELFWriter(header: WordFormat.word64.header(type: ELF.etEXEC))
        elf.add(ELFSection(name: ".rom", type: ELF.shtPROGBITS, content: .bytes([])))
        #expect(throws: LinkError("x: not a relocatable object")) { try LinkObject(path: "x", bytes: elf.write()) }
    }
}
