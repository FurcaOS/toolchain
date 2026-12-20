import Testing
@testable import UForkELF

@Suite("ELF writer")
struct ELFWriterTests {
    static let layouts: [(is64: Bool, order: ByteOrder)] = [(false, .little), (false, .big), (true, .little), (true, .big)]

    private func sample(is64: Bool, order: ByteOrder) -> [UInt8] {
        var w = ELFWriter(header: ELFHeader(is64: is64, order: order, type: ELF.etREL, machine: 0x5546, flags: 1))
        let text = w.add(ELFSection(name: ".text.f", type: ELF.shtPROGBITS, flags: ELF.shfALLOC | ELF.shfEXECINSTR,
                                    alignment: 16, content: .bytes([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])))
        let data = w.add(ELFSection(name: ".rodata.f", type: ELF.shtPROGBITS, flags: ELF.shfALLOC, alignment: 16,
                                    content: .bytes([UInt8](repeating: 0xaa, count: 16))))
        _ = data
        return w.write()
    }

    @Test("header and sections read back in every class and byte order", arguments: 0..<4)
    func structure(_ layout: Int) throws {
        let (is64, order) = Self.layouts[layout]
        let file = try ELFFile(bytes: sample(is64: is64, order: order))
        #expect(file.header.is64 == is64)
        #expect(file.header.order == order)
        #expect(file.header.type == ELF.etREL)
        #expect(file.header.machine == 0x5546)
        #expect(file.header.flags == 1)
        #expect(file.sections.map(\.name) == ["", ".text.f", ".rodata.f", ".symtab", ".strtab", ".shstrtab"])
        let text = try #require(file.section(named: ".text.f"))
        #expect(text.data == Array(1...16))
        #expect(text.offset % 16 == 0)
        #expect(text.alignment == 16)
        #expect(text.flags == ELF.shfALLOC | ELF.shfEXECINSTR)
        #expect(file.section(named: ".rodata.f")?.data == [UInt8](repeating: 0xaa, count: 16))
        #expect(file.sectionHeaderOffset % (is64 ? 8 : 4) == 0)
    }

    @Test("the same input gives the same bytes")
    func deterministic() {
        #expect(sample(is64: false, order: .little) == sample(is64: false, order: .little))
    }

    @Test("LEB128 and strings round-trip")
    func fields() throws {
        var w = FieldWriter(order: .big)
        w.uleb(624485)
        w.str("héllo")
        w.sleb(-123456)
        #expect(Array(w.bytes.prefix(3)) == [0xe5, 0x8e, 0x26])
        var r = FieldReader(order: .big, bytes: w.bytes)
        #expect(try r.uleb() == 624485)
        #expect(try r.str() == "héllo")
        #expect(Array(w.bytes.suffix(3)) == [0xc0, 0xbb, 0x78])
    }
}
