import Foundation
import FurcaDriver
import Testing
@testable import FurcaLink
import UForkELF

/// Two modules for real compilation: `t.main` calls `used` of `t.lib`.
func writeUsedUnused(in base: String) throws {
    let t = (base as NSString).appendingPathComponent("t")
    try FileManager.default.createDirectory(atPath: t, withIntermediateDirectories: true)
    try """
        export fn used(x: Fixnum) -> Fixnum = x + 1
        export fn unused(x: Fixnum) -> Fixnum = x - 1

        """.write(toFile: t + "/lib.furca", atomically: true, encoding: .utf8)
    try """
        import { debug_key } from ufork.dev
        import { used } from t.lib

        boot(caps) {
            let debug is Actor = caps[debug_key]
            send used(41) to debug
        }

        """.write(toFile: t + "/main.furca", atomically: true, encoding: .utf8)
}

/// Compiles `ufork.dev`, `t.lib` and `t.main` into `build`.
func compileUsedUnused(_ name: String, profile: BuildProfile = .debug) throws -> String {
    let dir = try scratchDirectory(name)
    let src = dir + "/src", build = dir + "/build"
    try writeUsedUnused(in: src)
    try compile("ufork/dev.furca", base: repositoryRoot + "/link", into: build, profile: profile)
    try compile("t/lib.furca", base: src, into: build, profile: profile)
    try compile("t/main.furca", base: src, into: build, profile: profile)
    return build
}

func readFile(_ path: String) -> [UInt8]? {
    FileManager.default.contents(atPath: path).map(Array.init)
}

@Suite("collecting objects")
struct CollectTests {
    private func messages(_ body: () throws(LinkErrors) -> Void) -> [String] {
        do {
            try body()
            return []
        } catch {
            return error.errors.map(\.message)
        }
    }

    @Test("compiled modules in depth-first post-order of their imports")
    func order() throws {
        let build = try compileUsedUnused("collect-order")
        let c = try CollectedObjects.collect(root: "t.main", search: ["/nonexistent", build], format: .word64,
                                             read: readFile)
        #expect(c.objects.map(\.module) == ["ufork.dev", "t.lib", "t.main"])
        #expect(c.index["t.lib"] == 1)
        #expect(c.root.module == "t.main")
    }

    @Test("an import by src string has no object")
    func srcImport() throws {
        let dir = try scratchDirectory("collect-src")
        try compile("examples/hello.furca", base: repositoryRoot + "/compiler/Tests/Fixtures", into: dir)
        let errors = messages { () throws(LinkErrors) in
            _ = try CollectedObjects.collect(root: "examples.hello", search: [dir], format: .word64, read: readFile)
        }
        #expect(errors == ["no object for 'https://ufork.org/lib/dev.asm', imported by examples.hello: "
                           + "modules imported by src string are not linked"])
    }

    @Test("a cycle of imports is named")
    func cycle() {
        var files = TestFiles()
        files.add(TestObject(module: "a", imports: [("b", [UInt8](repeating: 0, count: 32))]))
        files.add(TestObject(module: "b", imports: [("a", [UInt8](repeating: 0, count: 32))]))
        #expect(messages { () throws(LinkErrors) in _ = try files.collect("a") } == ["import cycle: a -> b -> a"])
    }

    @Test("an importer compiled against an older interface is out of date")
    func stale() {
        var cell = TestObject(module: "examples.cell")
        cell.interfaceText = "export actor Cell(var value: Any)"
        var old = cell
        old.interfaceText = "export actor Cell(value: Any)"
        var files = TestFiles()
        files.add(cell)
        files.add(TestObject(module: "examples.user", imports: [("examples.cell", old.interfaceHash)]))
        #expect(messages { () throws(LinkErrors) in _ = try files.collect("examples.user") } ==
                ["examples.user is out of date with respect to examples.cell: recompile it"])
        files.add(TestObject(module: "examples.user", imports: [("examples.cell", cell.interfaceHash)]))
        #expect(messages { () throws(LinkErrors) in _ = try files.collect("examples.user") }.isEmpty)
    }

    @Test("an object for another target, and a missing one")
    func format() {
        var files = TestFiles()
        files.add(TestObject(module: "main", imports: [("lib", [UInt8](repeating: 0, count: 32)),
                                                       ("gone", [UInt8](repeating: 0, count: 32))]))
        files.add(TestObject(module: "lib", format: .word32))
        #expect(messages { () throws(LinkErrors) in _ = try files.collect("main") } == [
            "build/lib.o: compiled for 32-bit words, but the target needs 64-bit words",
            "no object for the module gone, imported by main, in the search directories",
        ])
    }
}

@Suite("resolving symbols and placing tags")
struct SymbolTests {
    private func table(_ objects: [TestObject], root: String) throws -> SymbolTable {
        var files = TestFiles()
        for o in objects { files.add(o) }
        return try SymbolTable(files.collect(root))
    }

    private func messages(_ objects: [TestObject], root: String) -> [String] {
        do {
            _ = try table(objects, root: root)
            return []
        } catch let e as LinkErrors {
            return e.errors.map(\.message)
        } catch {
            return ["\(error)"]
        }
    }

    private let zero = [UInt8](repeating: 0, count: 32)

    @Test("compiled modules resolve, the constant to its word")
    func compiled() throws {
        let build = try compileUsedUnused("symbols-compiled")
        let c = try CollectedObjects.collect(root: "t.main", search: [build], format: .word64, read: readFile)
        let t = try SymbolTable(c)
        #expect(t.lookup("ufork.dev::debug_key") == .absolute(fixnum(0)))
        guard case .quad(let ref, let offset) = t.lookup("t.lib::used") else {
            Issue.record("t.lib::used is not in a section")
            return
        }
        #expect(ref.object == 1)
        #expect(offset == 0)
        #expect(c.objects[1].file.sections[ref.section].name == ".text.used")
    }

    @Test("an undefined symbol names the objects that refer to it")
    func undefined() {
        var main = TestObject(module: "main", imports: [("lib", zero)])
        main.sections = [TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit,
                                            executable: true,
                                            relocations: [(2, "lib::missing", .value64, 0),
                                                          (3, ".text.boot", .value64, 32)])]
        main.symbols = [TestObject.Symbol(name: "main::boot", section: ".text.boot")]
        var lib = TestObject(module: "lib")
        lib.sections = [TestObject.Section(name: ".rodata.x", words: [undefWord, undefWord, undefWord, undefWord],
                                           relocations: [(0, "lib::missing", .value64, 0)])]
        #expect(messages([lib, main], root: "main") == ["undefined symbol lib::missing, referred to by lib, main"])
    }

    @Test("two global definitions of one name")
    func duplicate() {
        var a = TestObject(module: "a", imports: [("b", zero)])
        a.symbols = [TestObject.Symbol(name: "x::y", section: nil, value: fixnum(1), type: ELF.sttOBJECT)]
        var b = TestObject(module: "b")
        b.symbols = [TestObject.Symbol(name: "x::y", section: nil, value: fixnum(2), type: ELF.sttOBJECT)]
        #expect(messages([a, b], root: "a") == ["x::y is defined twice: in build/b.o and build/a.o"])
    }

    @Test("one copy of an atom: the first object in layout order keeps its group")
    func atom() throws {
        func user(_ module: String, imports: [(String, [UInt8])]) -> TestObject {
            var o = TestObject(module: module, imports: imports)
            o.sections = [
                TestObject.Section(name: ".text.f", words: [instrT, fixnum(2), 0, 0] + endCommit, executable: true,
                                   relocations: [(2, "#hello", .value64, 0), (3, ".text.f", .value64, 32)]),
                TestObject.Section(name: ".rodata.#hello", words: [undefWord, undefWord, undefWord, undefWord],
                                   group: "#hello"),
            ]
            o.symbols = [TestObject.Symbol(name: "\(module)::f", section: ".text.f")]
            return o
        }
        let t = try table([user("lib", imports: []), user("main", imports: [("lib", zero)])], root: "main")
        guard case .quad(let ref, _) = t.lookup("#hello") else {
            Issue.record("#hello is not in a section")
            return
        }
        #expect(ref.object == 0)  // lib comes first
        #expect(t.groups["#hello"] == 0)
        let mainHello = t.collection.objects[1].file.index(of: ".rodata.#hello")!
        #expect(t.discarded.contains(SectionRef(object: 1, section: mainHello)))
        // main's reference resolves to lib's copy.
        let main = t.collection.objects[1]
        let symbol = main.file.symbols.firstIndex { $0.name == "#hello" }!
        #expect(t.resolve(object: 1, symbol: symbol) == .quad(ref, offset: 0))
    }

    @Test("an alias takes the value of its target")
    func alias() throws {
        var config = TestObject(module: "config", imports: [("dev", zero)])
        config.aliases = [("config::port", "dev::port")]
        var dev = TestObject(module: "dev")
        dev.symbols = [TestObject.Symbol(name: "dev::port", section: nil, value: fixnum(3), type: ELF.sttOBJECT)]
        let t = try table([dev, config], root: "config")
        #expect(t.lookup("config::port") == .absolute(fixnum(3)))
    }

    @Test("placed blocks go after fixed ones, in the order of their names")
    func tags() throws {
        var o = TestObject(module: "m")
        o.tags = [("m::Z#tags", 1, nil), ("m::B#tags", 2, nil), ("m::Fixed#tags", 4, 0), ("m::High#tags", 2, 7)]
        var t = try table([o], root: "m")
        try t.placeTags()
        let bases = Dictionary(uniqueKeysWithValues: t.blocks.map { ($0.name, $0.base) })
        #expect(bases == ["m::Fixed#tags": 0, "m::High#tags": 7, "m::B#tags": 4, "m::Z#tags": 6])
    }

    @Test("fixed blocks that overlap")
    func overlap() throws {
        var o = TestObject(module: "m")
        o.tags = [("m::A#tags", 4, 0), ("m::B#tags", 2, 3)]
        var t = try table([o], root: "m")
        #expect(throws: LinkErrors([LinkError("the fixed tag blocks m::A#tags and m::B#tags overlap")])) {
            try t.placeTags()
        }
    }
}
