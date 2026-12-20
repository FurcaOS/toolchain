import FurcaDriver
import FurcaTestSupport
import Testing
import UForkELF

@Suite("Objects: sections and relocations")
struct ObjectSectionTests {
    @Test("each declaration has its own .text and .rodata sections")
    func perDeclaration() throws {
        let text = """
        fn f(x: Fixnum) -> Fixnum { x + 1 }
        fn g() -> [Fixnum] { [1, 2] }
        record P(a: Fixnum)
        """
        let file = try object(text, module: "m")
        let names = file.sections.map(\.name)
        #expect(names.contains(".text.f"))
        #expect(names.contains(".text.g"))
        #expect(names.contains(".rodata.P"))
        #expect(!names.contains(".rodata.f"))
        for section in file.sections where section.name.hasPrefix(".text.") || section.name.hasPrefix(".rodata.") {
            #expect(section.alignment == 16)
            #expect(section.size % 16 == 0)
            #expect(section.offset % 16 == 0)
        }
        #expect(file.section(named: ".text.f")?.flags == ELF.shfALLOC | ELF.shfEXECINSTR)
        #expect(file.section(named: ".rodata.P")?.flags == ELF.shfALLOC)
    }

    @Test("the relocations of hello.o follow object format §10.2")
    func helloRelocations() throws {
        let file = try object(try Fixtures.hello.text())
        let text = try #require(file.section(named: ".text.boot"))
        let rows = try file.relocationRows(of: ".text.boot")
        #expect(rows.allSatisfy { $0.type == UForkRelocation.value32.rawValue })
        // q0 is `msg 0`, continuing at q1 through a relocation against the
        // section symbol; the word itself holds 0.
        let first = try #require(rows.first)
        #expect(first.offset == 0x0c && first.symbol == ".text.boot" && first.addend == 0x10)
        #expect(Array(text.data[0..<16]) == [0x0B, 0, 0, 0, 0x18, 0, 0, 0x80, 0, 0, 0, 0x80, 0, 0, 0, 0])
        #expect(rows.contains { $0.symbol == "https://ufork.org/lib/dev.asm::debug_key" && $0.addend == 0 && $0.offset % 16 == 8 })
        #expect(rows.contains { $0.symbol == "#hello" && $0.addend == 0 })
        let reason = try #require(rows.first { $0.symbol == ".rodata.boot" })
        #expect(reason.addend == 0 && reason.offset % 16 == 8)
        // One relocation per continuation, two for the `if`, and one each
        // for the import, the atom and the reason.
        let quads = Int(text.size) / 16
        var continuations = 0
        for qi in 0..<quads {
            let op = text.data[qi * 16 + 4]
            continuations += op == 3 ? 2 : (op == 15 || op == 1 ? 0 : 1)
        }
        #expect(rows.count == continuations + 3)
        // The reason is the pair of the kind #pattern and the site, the
        // quad that pushes it.
        let rodata = try file.relocationRows(of: ".rodata.boot")
        #expect(rodata.count == 2)
        #expect(rodata[0].offset == 0x04 && rodata[0].symbol == "#pattern")
        #expect(rodata[1].offset == 0x08 && rodata[1].symbol == ".text.boot")
        #expect(UInt64(rodata[1].addend) == reason.offset - 8)
    }

    @Test("words that relocations fill in hold zero", arguments: WordFormat.allCases)
    func zeroWords(_ format: WordFormat) throws {
        let file = try object(try Fixtures.hello.text(), format: format)
        let text = try #require(file.section(named: ".text.boot"))
        let rows = try file.relocationRows(of: ".text.boot")
        let w = format.wordSize
        for row in rows {
            #expect(text.data[Int(row.offset)..<(Int(row.offset) + w)].allSatisfy { $0 == 0 })
        }
        let expected: UForkRelocation = format.valueRelocation
        #expect(rows.allSatisfy { $0.type == expected.rawValue })
        #expect(text.size % UInt64(format.quadSize) == 0)
    }
}
