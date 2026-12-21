import Testing
@testable import FurcaLink
import UForkELF

@Suite("garbage collection, layout and relocation")
struct LayoutTests {
    private func link(_ build: String, root: String = "t.main") throws -> (SymbolTable, KeptSections, LaidOut) {
        let c = try CollectedObjects.collect(root: root, search: [build], format: .word64, read: readFile)
        var t = try SymbolTable(c)
        try t.placeTags()
        let kept = try KeptSections.collect(t, rootModule: root)
        return (t, kept, try LaidOut.layOut(t, kept: kept, format: .word64))
    }

    private func names(_ t: SymbolTable, _ kept: KeptSections) -> [String] {
        kept.sections.map { ref in
            let o = t.collection.objects[ref.object]
            return o.module + o.file.sections[ref.section].name
        }
    }

    @Test("an unused function and a constants-only module are dropped")
    func dropped() throws {
        let build = try compileUsedUnused("gc-dropped")
        let (t, kept, _) = try link(build)
        let kept_ = names(t, kept)
        #expect(kept_.contains("t.lib.text.used"))
        #expect(!kept_.contains("t.lib.text.unused"))
        #expect(!kept_.contains { $0.hasPrefix("ufork.dev") })
        #expect(kept_.contains("t.main.text.boot"))
        // The root's section has no referrer; `used` was reached from `boot`.
        let used = kept.sections.first { names(t, KeptSections(sections: [$0], referrer: [:], root: $0,
                                                              rootOffset: 0)) == ["t.lib.text.used"] }!
        let boot = kept.root
        #expect(kept.referrer[used] == boot)
        #expect(kept.referrer[boot] == nil)
    }

    @Test("a two-module layout: imported module first, sections in header order, contiguous")
    func addresses() throws {
        let build = try compileUsedUnused("gc-layout")
        let (t, kept, laid) = try link(build)
        var next = LaidOut.firstSectionQuad
        var objects: [Int] = []
        for ref in kept.sections {
            #expect(laid.address[ref] == next)
            next += t.collection.objects[ref.object].file.sections[ref.section].size / 32
            objects.append(ref.object)
        }
        #expect(objects == objects.sorted())  // t.lib before t.main
        #expect(laid.quads == next)
        #expect(UInt64(laid.rom.count) == next * 32)
        #expect(laid.entry == laid.address[kept.root])
        // The entry quad: [#instr_t, dup, +0, root].
        let entry = Array(laid.rom[(16 * 32)..<(17 * 32)])
        let expected = try WordFormat.word64.bytes([
            WordFormat.word64.encode(.rom(11)), WordFormat.word64.encode(.fixnum(22)),
            WordFormat.word64.encode(.fixnum(0)), laid.entry,
        ])
        #expect(entry == expected)
    }

    @Test("relocations: value, tag and plain")
    func relocations() throws {
        var m = TestObject(module: "m")
        m.tags = [("m::P#tags", 3, nil), ("m::F#tags", 2, 0)]
        m.symbols = [
            TestObject.Symbol(name: "m::boot", section: ".text.boot"),
            TestObject.Symbol(name: "m::k", section: nil, value: fixnum(7), type: ELF.sttOBJECT),
        ]
        m.sections = [
            TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit, executable: true,
                               relocations: [(2, "m::k", .value64, 0), (3, ".text.boot", .value64, 32)]),
            TestObject.Section(name: ".rodata.boot", words: [ReservedQuad.pairT.rawValue, 0, 0, undefWord],
                               relocations: [(1, "m::P#tags", .tag64, 2), (2, ".text.boot", .abs64, 8)]),
        ]
        // .rodata.boot is not reached from boot, so make boot refer to it.
        m.sections[0].relocations[0] = (2, ".rodata.boot", .value64, 0)
        var files = TestFiles()
        files.add(m)
        var t = try SymbolTable(files.collect("m"))
        try t.placeTags()
        let kept = try KeptSections.collect(t, rootModule: "m")
        let laid = try LaidOut.layOut(t, kept: kept, format: .word64)
        func word(_ quad: Int, _ field: Int) -> UInt64 {
            let at = quad * 32 + field * 8
            return laid.rom[at..<(at + 8)].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        #expect(word(17, 2) == 19)  // .rodata.boot follows the two quads of .text.boot
        #expect(word(17, 3) == 18)
        #expect(word(19, 1) == fixnum(2 + 2))  // P is placed after the fixed F at 0..1
        #expect(word(19, 2) == 17 * 32 + 8)

    }

    @Test("a value relocation to a position inside a quad is refused")
    func misaligned() throws {
        var m = TestObject(module: "m")
        m.symbols = [TestObject.Symbol(name: "m::boot", section: ".text.boot")]
        m.sections = [TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit,
                                         executable: true,
                                         relocations: [(2, ".text.boot", .value64, 8), (3, ".text.boot", .value64, 32)])]
        var files = TestFiles()
        files.add(m)
        let t = try SymbolTable(files.collect("m"))
        let kept = try KeptSections.collect(t, rootModule: "m")
        #expect(throws: LinkErrors([LinkError("build/m.o: the relocation at 0x10 of .text.boot: "
                                              + "the address 0x228 is not a quad of the image")])) {
            try LaidOut.layOut(t, kept: kept, format: .word64)
        }
    }

    @Test("a root module without boot")
    func noBoot() throws {
        var files = TestFiles()
        files.add(TestObject(module: "m"))
        let t = try SymbolTable(files.collect("m"))
        #expect(throws: LinkErrors([LinkError("the root module m has no boot")])) {
            try KeptSections.collect(t, rootModule: "m")
        }
    }
}
