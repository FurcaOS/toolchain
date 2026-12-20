import FurcaDriver
import FurcaTestSupport
import Testing
import UForkELF

@Suite("Objects: symbols, tag blocks and atoms")
struct ObjectSymbolTests {
    static let source = """
    export fn f(x: Fixnum) -> Fixnum { helper(x) }
    fn helper(x: Fixnum) -> Fixnum { x * 2 }
    export const answer = 42
    export protocol P { on a(); on b() }
    export protocol Q at 100 { on c() }
    """

    private func symbol(_ file: ELFFile, _ name: String) -> ELFFile.Symbol? {
        file.symbols.first { $0.name == name }
    }

    @Test("a debug object names its private declarations with local symbols")
    func debugSymbols() throws {
        let file = try object(Self.source, module: "m")
        let f = try #require(symbol(file, "m::f"))
        #expect(f.binding == ELF.stbGLOBAL && f.type == ELF.sttFUNC)
        #expect(file.sections[Int(f.sectionIndex)].name == ".text.f")
        #expect(f.size == file.sections[Int(f.sectionIndex)].size)
        let helper = try #require(symbol(file, "m::helper"))
        #expect(helper.binding == ELF.stbLOCAL && helper.type == ELF.sttFUNC)
        let answer = try #require(symbol(file, "m::answer"))
        #expect(answer.sectionIndex == ELF.shnABS && answer.value == 0x8000_002A)
    }

    @Test("a release object has only the symbols that linking needs")
    func releaseSymbols() throws {
        let file = try object(Self.source, module: "m", profile: .release)
        #expect(symbol(file, "m::helper") == nil)
        #expect(symbol(file, "m::f") != nil)
        #expect(file.symbols.filter { $0.binding == ELF.stbLOCAL }.allSatisfy { $0.name.isEmpty })
    }

    @Test("tag blocks: placed by the linker unless 'at' fixes them")
    func tagBlocks() throws {
        for profile in BuildProfile.allCases {
            let file = try object(Self.source, module: "m", profile: profile)
            let p = try #require(symbol(file, "m::P#tags"))
            #expect(p.type == UFork.sttTags && p.sectionIndex == UFork.shnTags && p.value == 0 && p.size == 2)
            let q = try #require(symbol(file, "m::Q#tags"))
            #expect(q.sectionIndex == ELF.shnABS && q.value == 100 && q.size == 1)
        }
    }

    @Test("dispatch and sends use tag relocations against the blocks")
    func tagRelocation() throws {
        let text = "actor A { on tell(v: Fixnum) { } }\nactor B(a: A) { on go() { send a.tell(5) } }"
        let file = try object(text, module: "m")
        let rows = try file.relocationRows(of: ".text.B")
        let tags = rows.filter { $0.type == UForkRelocation.tag32.rawValue }.map { "\($0.symbol)+\($0.addend)" }
        #expect(tags == ["m::B#tags+0", "m::A#tags+0"])
        let block = try #require(symbol(file, "m::A#tags"))
        #expect(block.type == UFork.sttTags && block.binding == ELF.stbGLOBAL)
    }

    @Test("atoms and symbol_t are COMDAT groups")
    func atomGroups() throws {
        let file = try object(try Fixtures.hello.text())
        let groups = file.sections.filter { $0.type == ELF.shtGROUP }
        #expect(groups.count == 3)
        let signatures = groups.map { file.symbols[Int($0.info)].name }
        #expect(signatures == ["#hello", "#pattern", "#:symbol_t"])
        let (flags, members) = try file.group(groups[0])
        #expect(flags == ELF.grpCOMDAT)
        #expect(members.map { file.sections[$0].name } == [".rodata.#hello", ".rela.rodata.#hello"])
        let atom = try #require(file.section(named: ".rodata.#hello"))
        #expect(atom.size == 6 * 16 && atom.flags == ELF.shfALLOC | ELF.shfGROUP)
        let hello = try #require(symbol(file, "#hello"))
        #expect(hello.binding == ELF.stbWEAK && hello.type == ELF.sttOBJECT && hello.size == 0x60)
        // T of the atom is symbol_t, X its first pair; each pair but the last
        // links to the next.
        let rows = try file.relocationRows(of: ".rodata.#hello")
        #expect(rows.count == 6)
        #expect(rows[0].offset == 0 && rows[0].symbol == "#:symbol_t")
        #expect(rows[1].offset == 4 && rows[1].symbol == ".rodata.#hello" && rows[1].addend == 16)
        // The first pair holds the code point of 'h' and the last ends in #nil.
        #expect(Array(atom.data[16..<28]) == [0x0C, 0, 0, 0, 0x68, 0, 0, 0x80, 0, 0, 0, 0])
        #expect(Array(atom.data[80 + 8..<80 + 12]) == [1, 0, 0, 0])
        let symbolType = try #require(file.section(named: ".rodata.#:symbol_t"))
        #expect(symbolType.data == [5, 0, 0, 0, 1, 0, 0, 0x80, 0, 0, 0, 0, 0, 0, 0, 0])
    }
}
