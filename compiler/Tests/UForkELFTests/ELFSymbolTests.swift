import Testing
@testable import UForkELF

@Suite("ELF writer: symbols and relocations")
struct ELFSymbolTests {
    private func sample(is64: Bool, order: ByteOrder) -> [UInt8] {
        var w = ELFWriter(header: ELFHeader(is64: is64, order: order, type: ELF.etREL, machine: 0x5546, flags: 0))
        let group = w.add(ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                     content: .group(signature: SymbolID(index: 0), flags: 0, members: [])))
        let text = w.add(ELFSection(name: ".text.boot", type: ELF.shtPROGBITS, flags: ELF.shfALLOC | ELF.shfEXECINSTR,
                                    alignment: 16, content: .bytes([UInt8](repeating: 0, count: 32))))
        let atom = w.add(ELFSection(name: ".rodata.#hello", type: ELF.shtPROGBITS, flags: ELF.shfALLOC | ELF.shfGROUP,
                                    alignment: 16, content: .bytes([UInt8](repeating: 0, count: 16))))
        // A global first, then locals: the writer must put the locals first.
        let boot = w.add(ELFSymbol(name: "m::boot", size: 32, type: ELF.sttFUNC, binding: ELF.stbGLOBAL, section: .section(text)))
        let imported = w.add(ELFSymbol(name: "lib::x", type: ELF.sttNOTYPE, binding: ELF.stbGLOBAL, section: .undefined))
        let hello = w.add(ELFSymbol(name: "#hello", size: 16, type: ELF.sttOBJECT, binding: ELF.stbWEAK, section: .section(atom)))
        let textSymbol = w.sectionSymbol(text)
        let hidden = w.add(ELFSymbol(name: "m::helper", type: ELF.sttFUNC, binding: ELF.stbGLOBAL, visibility: ELF.stvHIDDEN,
                                     section: .section(text)))
        _ = (boot, hidden)
        w.replace(group, with: ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                          content: .group(signature: hello, flags: ELF.grpCOMDAT, members: [atom])))
        var rela = ELFSection(name: ".rela.text.boot", type: ELF.shtRELA, flags: ELF.shfINFOLINK, alignment: is64 ? 8 : 4,
                              content: .relocations(target: text, [
                                  ELFRelocation(offset: 0x0c, symbol: textSymbol, type: 1, addend: 0x10),
                                  ELFRelocation(offset: 0x18, symbol: imported, type: 1, addend: 0),
                                  ELFRelocation(offset: 0x1c, symbol: hello, type: 2, addend: -1),
                              ]))
        rela.entrySize = 0
        w.add(rela)
        w.add(ELFSection(name: ".note.furca", type: ELF.shtNOTE, alignment: 4,
                         content: .notes([ELFNote(owner: "Furca", type: 1, descriptor: [1, 2, 3])])))
        return w.write()
    }

    @Test("locals come first and sh_info names the first global", arguments: [false, true])
    func symbols(_ is64: Bool) throws {
        let file = try ELFFile(bytes: sample(is64: is64, order: is64 ? .little : .big))
        let symbols = file.symbols
        #expect(symbols.count == 6)
        #expect(symbols[0].name == "" && symbols[0].type == ELF.sttNOTYPE)
        #expect(symbols[1].type == ELF.sttSECTION && symbols[1].binding == ELF.stbLOCAL)
        #expect(Int(symbols[1].sectionIndex) == file.index(of: ".text.boot"))
        #expect(file.firstGlobalSymbol == 2)
        #expect(symbols[2...].map(\.name) == ["m::boot", "lib::x", "#hello", "m::helper"])
        #expect(symbols[3].sectionIndex == ELF.shnUNDEF)
        #expect(symbols[4].binding == ELF.stbWEAK)
        #expect(symbols[5].visibility == ELF.stvHIDDEN)
        #expect(symbols[2].size == 32)
        let symtab = try #require(file.section(named: ".symtab"))
        #expect(file.sections[Int(symtab.link)].name == ".strtab")
    }

    @Test("relocations name the renumbered symbols and their target section", arguments: [false, true])
    func relocations(_ is64: Bool) throws {
        let file = try ELFFile(bytes: sample(is64: is64, order: .little))
        let rela = try #require(file.section(named: ".rela.text.boot"))
        #expect(rela.type == ELF.shtRELA)
        #expect(rela.flags == ELF.shfINFOLINK)
        #expect(file.sections[Int(rela.info)].name == ".text.boot")
        #expect(file.sections[Int(rela.link)].name == ".symtab")
        #expect(rela.entrySize == (is64 ? 24 : 12))
        let entries = try file.relocations(of: rela)
        #expect(entries.map(\.offset) == [0x0c, 0x18, 0x1c])
        #expect(entries.map { file.symbols[$0.symbol].name } == ["", "lib::x", "#hello"])
        #expect(entries.map(\.type) == [1, 1, 2])
        #expect(entries.map(\.addend) == [0x10, 0, -1])
    }

    @Test("a COMDAT group names its signature and members", arguments: [false, true])
    func group(_ is64: Bool) throws {
        let file = try ELFFile(bytes: sample(is64: is64, order: .big))
        let group = try #require(file.section(named: ".group"))
        #expect(group.type == ELF.shtGROUP)
        #expect(group.entrySize == 4)
        #expect(file.symbols[Int(group.info)].name == "#hello")
        let (flags, members) = try file.group(group)
        #expect(flags == ELF.grpCOMDAT)
        #expect(members.map { file.sections[$0].name } == [".rodata.#hello"])
        #expect(file.section(named: ".rodata.#hello")?.flags == ELF.shfALLOC | ELF.shfGROUP)
    }

    @Test("notes read back with owner, type and descriptor")
    func notes() throws {
        let file = try ELFFile(bytes: sample(is64: false, order: .little))
        let note = try #require(file.section(named: ".note.furca"))
        #expect(try file.notes(note) == [ELFNote(owner: "Furca", type: 1, descriptor: [1, 2, 3])])
        #expect(note.data.count == 12 + 8 + 4)
    }
}
