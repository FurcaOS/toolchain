import Foundation
import FurcaDriver
import Testing
@testable import FurcaLink
import UForkELF

/// The objects that the Furca linker's own tests read (link/tests/fixtures),
/// and what stage 0 makes of them: the dump of each object
/// (link/tests/lib/elf_test.expected) and the collection of each case of
/// link/tests/fixtures/collect (collect_test.expected). The Furca linker
/// must print the same. With FURCA_WRITE_LINK_FIXTURES=1 the test writes
/// the files; otherwise it checks that they are up to date.
@Suite("link fixtures")
struct LinkFixtureTests {
    static let fixtures = repositoryRoot + "/link/tests/fixtures"
    static let expected = repositoryRoot + "/link/tests/lib/elf_test.expected"
    static let collectExpected = repositoryRoot + "/link/tests/lib/collect_test.expected"
    static let symbolsExpected = repositoryRoot + "/link/tests/lib/symbols_test.expected"
    static let gcExpected = repositoryRoot + "/link/tests/lib/gc_test.expected"

    /// A case of collection: objects below fixtures/collect/<name>, the
    /// root, the search directories and the target's word format.
    struct CollectCase {
        var name: String
        var objects: [TestObject] = []
        var root: String
        var search: [String]
        var format: WordFormat = .word64
    }

    static let zero = [UInt8](repeating: 0, count: 32)

    static func collectCases() -> [CollectCase] {
        func dir(_ name: String) -> String { "fixtures/collect/" + name }
        var cell = TestObject(module: "examples.cell")
        cell.interfaceText = "export actor Cell(var value: Any)"
        var old = cell
        old.interfaceText = "export actor Cell(value: Any)"
        return [
            CollectCase(name: "order", objects: [
                TestObject(module: "main", imports: [("lib1", zero), ("lib2", zero)]),
                TestObject(module: "lib1", imports: [("lib2", zero)]),
                TestObject(module: "lib2"),
            ], root: "main", search: [dir("none"), dir("order")]),
            CollectCase(name: "cycle", objects: [
                TestObject(module: "a", imports: [("b", zero)]),
                TestObject(module: "b", imports: [("a", zero)]),
            ], root: "a", search: [dir("cycle")]),
            CollectCase(name: "stale", objects: [
                cell, TestObject(module: "examples.user", imports: [("examples.cell", old.interfaceHash)]),
            ], root: "examples.user", search: [dir("stale")]),
            CollectCase(name: "format", objects: [
                TestObject(module: "main", imports: [("lib", zero), ("gone", zero)]),
                TestObject(module: "lib", format: .word32),
            ], root: "main", search: [dir("format")]),
            CollectCase(name: "golden", root: "examples.hello", search: ["fixtures/golden"]),
            CollectCase(name: "src", root: "examples.hello", search: ["fixtures/js"], format: .word32),
        ]
    }

    /// The cases of symbol resolution and tag placement, below
    /// fixtures/symbols/<name>, from stage 0's SymbolTests.
    static func symbolCases() -> [CollectCase] {
        func dir(_ name: String) -> String { "fixtures/symbols/" + name }
        var main = TestObject(module: "main", imports: [("lib", zero)])
        main.sections = [TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit,
                                            executable: true,
                                            relocations: [(2, "lib::missing", .value64, 0),
                                                          (3, ".text.boot", .value64, 32)])]
        main.symbols = [TestObject.Symbol(name: "main::boot", section: ".text.boot")]
        var lib = TestObject(module: "lib")
        lib.sections = [TestObject.Section(name: ".rodata.x", words: [undefWord, undefWord, undefWord, undefWord],
                                           relocations: [(0, "lib::missing", .value64, 0)])]
        var a = TestObject(module: "a", imports: [("b", zero)])
        a.symbols = [TestObject.Symbol(name: "x::y", section: nil, value: fixnum(1), type: ELF.sttOBJECT)]
        var b = TestObject(module: "b")
        b.symbols = [TestObject.Symbol(name: "x::y", section: nil, value: fixnum(2), type: ELF.sttOBJECT)]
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
        var config = TestObject(module: "config", imports: [("dev", zero)])
        config.aliases = [("config::port", "dev::port")]
        var dev = TestObject(module: "dev")
        dev.symbols = [TestObject.Symbol(name: "dev::port", section: nil, value: fixnum(3), type: ELF.sttOBJECT)]
        var tags = TestObject(module: "m")
        tags.tags = [("m::Z#tags", 1, nil), ("m::B#tags", 2, nil), ("m::Fixed#tags", 4, 0), ("m::High#tags", 2, 7)]
        var overlap = TestObject(module: "m")
        overlap.tags = [("m::A#tags", 4, 0), ("m::B#tags", 2, 3)]
        return [
            CollectCase(name: "undefined", objects: [lib, main], root: "main", search: [dir("undefined")]),
            CollectCase(name: "duplicate", objects: [a, b], root: "a", search: [dir("duplicate")]),
            CollectCase(name: "atom", objects: [user("lib", imports: []), user("main", imports: [("lib", zero)])],
                        root: "main", search: [dir("atom")]),
            CollectCase(name: "alias", objects: [dev, config], root: "config", search: [dir("alias")]),
            CollectCase(name: "tags", objects: [tags], root: "m", search: [dir("tags")]),
            CollectCase(name: "overlap", objects: [overlap], root: "m", search: [dir("overlap")]),
            CollectCase(name: "golden", root: "examples.hello", search: ["fixtures/golden"]),
        ]
    }

    /// The modules of the garbage collection case "dropped": `t.lib` has an
    /// unused function and an actor whose handlers nobody calls; `t.main`
    /// calls `used` and creates the actor; `ufork.dev` only gives constants.
    static let gcSources = [
        ("t/lib.furca", """
            export fn used(x: Fixnum) -> Fixnum = x + 1
            export fn unused(x: Fixnum) -> Fixnum = x - 1

            export actor Cell(var value: Fixnum) {
                on read() -> Fixnum { value }
                on write(v: Fixnum) -> Fixnum {
                    value = v
                    v
                }
            }

            """),
        ("t/main.furca", """
            import { debug_key } from ufork.dev
            import { used, Cell } from t.lib

            boot(caps) {
                let debug is Actor = caps[debug_key]
                let cell = create Cell(used(41))
                send cell to debug
            }

            """),
    ]

    /// The objects of the case "dropped", by path below fixtures/gc/dropped.
    static func gcObjects() throws -> [(path: String, bytes: [UInt8])] {
        let dir = try scratchDirectory("fixtures-gc")
        let src = dir + "/src", build = dir + "/build"
        try FileManager.default.createDirectory(atPath: src + "/t", withIntermediateDirectories: true)
        for (file, text) in gcSources { try text.write(toFile: src + "/" + file, atomically: true, encoding: .utf8) }
        try compile("ufork/dev.furca", base: repositoryRoot + "/link", into: build)
        var result: [(String, [UInt8])] = []
        for module in ["ufork.dev", "t.lib", "t.main"] {
            if module != "ufork.dev" { try compile(module.replacingOccurrences(of: ".", with: "/") + ".furca",
                                                   base: src, into: build) }
            let relative = CollectedObjects.relativePath(of: module)
            result.append((relative, readFile(build + "/" + relative)!))
        }
        return result
    }

    /// The other cases of garbage collection: a root without `boot`, and a
    /// section that refers to its own, discarded, copy of a group.
    static func gcCases() -> [CollectCase] {
        func dir(_ name: String) -> String { "fixtures/gc/" + name }
        func user(_ module: String, own: Bool) -> TestObject {
            var o = TestObject(module: module, imports: module == "main" ? [("lib", zero)] : [])
            o.sections = [
                TestObject.Section(name: ".text.f", words: [instrT, fixnum(2), 0, 0] + endCommit, executable: true,
                                   relocations: [(2, own ? ".rodata.#hello" : "#hello", .value64, 0),
                                                 (3, ".text.f", .value64, 32)]),
                TestObject.Section(name: ".rodata.#hello", words: [undefWord, undefWord, undefWord, undefWord],
                                   group: "#hello"),
            ]
            o.symbols = [TestObject.Symbol(name: "\(module)::boot", section: ".text.f")]
            return o
        }
        return [
            CollectCase(name: "noboot", objects: [TestObject(module: "m")], root: "m", search: [dir("noboot")]),
            CollectCase(name: "discard", objects: [user("lib", own: false), user("main", own: true)],
                        root: "main", search: [dir("discard")]),
        ]
    }

    /// What stage 0 keeps for each case of garbage collection: the root, then
    /// each kept section in layout order with the section that reached it;
    /// or the errors.
    static func gcText() throws -> String {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var lines: [String] = []
        let cases = [CollectCase(name: "dropped", root: "t.main", search: ["fixtures/gc/dropped"])] + gcCases()
        for c in cases {
            do {
                let collected = try CollectedObjects.collect(root: c.root, search: c.search, format: c.format) { files[$0] }
                var t = try SymbolTable(collected)
                try t.placeTags()
                let kept = try KeptSections.collect(t, rootModule: c.root)
                func name(_ ref: SectionRef) -> String {
                    let o = t.collection.objects[ref.object]
                    return o.module + o.file.sections[ref.section].name
                }
                lines.append("\(c.name): root \(name(kept.root))+\(kept.rootOffset)")
                for ref in kept.sections {
                    lines.append("\(c.name): keep \(name(ref))" + (kept.referrer[ref].map { " from " + name($0) } ?? ""))
                }
            } catch {
                lines += error.errors.map { "\(c.name): \($0.message)" }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// What stage 0 resolves for each symbol case: the errors, or the tag
    /// blocks after placement, the discarded sections, the kept groups and
    /// the definitions, each sorted.
    static func symbolsText() throws -> String {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var lines: [String] = []
        for c in symbolCases() {
            do {
                let collected = try CollectedObjects.collect(root: c.root, search: c.search, format: c.format) { files[$0] }
                var t = try SymbolTable(collected)
                try t.placeTags()
                for block in t.blocks {
                    lines.append("\(c.name): block \(block.name) base \(block.base) size \(block.size) fixed \(block.fixed ? 1 : 0)")
                }
                for d in t.discarded.sorted() { lines.append("\(c.name): discarded \(d.object):\(d.section)") }
                for g in t.groups.keys.sorted() { lines.append("\(c.name): group \(g) \(t.groups[g]!)") }
                for name in t.definitions.keys.sorted() {
                    let what: String
                    switch t.lookup(name)! {
                    case .quad(let ref, let offset): what = "quad \(ref.object):\(ref.section)+\(offset)"
                    case .absolute(let w): what = "abs " + String(format: "%016llx", w)
                    case .tags(let b): what = "tags \(b)"
                    }
                    lines.append("\(c.name): def \(name) \(what)")
                }
                for name in t.aliases.keys.sorted() {
                    let what: String
                    switch t.lookup(name) {
                    case .quad(let ref, let offset)?: what = "quad \(ref.object):\(ref.section)+\(offset)"
                    case .absolute(let w)?: what = "abs " + String(format: "%016llx", w)
                    case .tags(let b)?: what = "tags \(b)"
                    case nil: what = "none"
                    }
                    lines.append("\(c.name): alias \(name) \(what)")
                }
            } catch {
                lines += error.errors.map { "\(c.name): \($0.message)" }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every fixture file, by its path below link/tests.
    static func fixtureFiles() throws -> [(path: String, bytes: [UInt8])] {
        var result = try objects().map { ("fixtures/" + $0.path, $0.bytes) }
        for c in collectCases() {
            for o in c.objects {
                result.append(("fixtures/collect/\(c.name)/" + CollectedObjects.relativePath(of: o.module), o.bytes()))
            }
        }
        for c in symbolCases() {
            for o in c.objects {
                result.append(("fixtures/symbols/\(c.name)/" + CollectedObjects.relativePath(of: o.module), o.bytes()))
            }
        }
        for (path, bytes) in try gcObjects() { result.append(("fixtures/gc/dropped/" + path, bytes)) }
        for c in gcCases() {
            for o in c.objects {
                result.append(("fixtures/gc/\(c.name)/" + CollectedObjects.relativePath(of: o.module), o.bytes()))
            }
        }
        return result
    }

    /// What stage 0 collects for each case, one line per module order or
    /// error; and for the Fibonacci program, compiled from link/tests.
    static func collectText() throws -> String {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var lines: [String] = []
        func report(_ name: String, _ body: () throws(LinkErrors) -> CollectedObjects) {
            do {
                let c = try body()
                lines.append("\(name): ok " + c.objects.map(\.module).joined(separator: " "))
            } catch {
                lines += error.errors.map { "\(name): \($0.message)" }
            }
        }
        for c in collectCases() {
            report(c.name) { () throws(LinkErrors) in
                try CollectedObjects.collect(root: c.root, search: c.search, format: c.format) { files[$0] }
            }
        }
        let build = try scratchDirectory("fixtures-fib")
        try compile("ufork/dev.furca", base: repositoryRoot + "/link", into: build)
        try compile("examples/fib.furca", base: repositoryRoot + "/link/tests", into: build)
        try compile("examples/program.furca", base: repositoryRoot + "/link/tests", into: build)
        report("fib") { () throws(LinkErrors) in
            try CollectedObjects.collect(root: "examples.program", search: [build], format: .word64, read: readFile)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The objects, by path below link/tests/fixtures, in the order the
    /// Furca test reads them.
    static func objects() throws -> [(path: String, bytes: [UInt8])] {
        let golden = goldenObjects().files
        var result: [(String, [UInt8])] = [
            ("golden/examples/hello.o", golden["build/examples/hello.o"]!),
            ("golden/ufork/dev.o", golden["build/ufork/dev.o"]!),
        ]
        let build = try scratchDirectory("fixtures")
        for (name, target) in [("js", Target.js), ("fpga", Target.fpga)] {
            let path = try compile("examples/hello.furca", base: repositoryRoot + "/compiler/Tests/Fixtures", into: build + "/" + name,
                                   target: target)
            result.append(("\(name)/examples/hello.o", Array(try Data(contentsOf: URL(fileURLWithPath: path)))))
        }
        return result
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// What stage 0 reads from an object, one fact per line.
    static func dump(_ path: String, _ bytes: [UInt8]) throws -> String {
        let o = try LinkObject(path: path, bytes: bytes)
        let f = o.file
        let width = f.header.is64 ? 16 : 8
        func h(_ v: UInt64) -> String {
            let s = String(v, radix: 16)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        var lines = ["object \(path)"]
        lines.append("header class \(f.header.is64 ? 64 : 32) order \(f.header.order == .little ? "little" : "big") "
                     + "type \(f.header.type) machine \(f.header.machine) flags \(f.header.flags)")
        lines.append("module \(o.note.name) profile \(o.note.profile) language \(o.note.language) "
                     + "producer \(o.note.producer) source \(hex(o.note.source))")
        for i in o.imports { lines.append("import \(i.name) src \(i.isSrc ? 1 : 0) hash \(hex(i.interfaceHash))") }
        for t in o.typedNames { lines.append("typed \(t.symbol) \(t.type)") }
        for a in o.aliases { lines.append("alias \(a.symbol) \(a.target)") }
        lines.append("interface \(hex(o.interfaceHash))")
        for (index, s) in f.sections.enumerated() where index > 0 {
            lines.append("section \(index) \(s.name) type \(s.type) flags \(s.flags) size \(s.size) "
                         + "link \(s.link) info \(s.info)")
        }
        for (index, s) in f.symbols.enumerated() where index > 0 {
            lines.append("symbol \(index) \(s.name) value \(h(s.value)) size \(s.size) type \(s.type) "
                         + "bind \(s.binding) vis \(s.visibility) shndx \(s.sectionIndex)")
        }
        for section in o.relocations.keys.sorted() {
            for r in o.relocations[section]! {
                lines.append("rela \(section) offset \(r.offset) symbol \(r.symbol) type \(r.type) addend \(r.addend)")
            }
        }
        for g in o.groups {
            lines.append("group \(g.section) \(g.signature) flags \(g.flags) members "
                         + g.members.map(String.init).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    @Test("the fixtures and stage 0's reading of them are up to date")
    func upToDate() throws {
        let tests = repositoryRoot + "/link/tests/"
        let files = try Self.fixtureFiles()
        let dumps = try Self.objects().map { try Self.dump($0.path, $0.bytes) }.joined()
        let texts = [(Self.expected, dumps), (Self.collectExpected, try Self.collectText()),
                     (Self.symbolsExpected, try Self.symbolsText()), (Self.gcExpected, try Self.gcText())]
        let fm = FileManager.default
        if ProcessInfo.processInfo.environment["FURCA_WRITE_LINK_FIXTURES"] == "1" {
            for (path, bytes) in files {
                let url = URL(fileURLWithPath: tests + path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(bytes).write(to: url)
            }
            for (path, text) in texts { try text.write(toFile: path, atomically: true, encoding: .utf8) }
        }
        for (path, bytes) in files {
            let written = fm.contents(atPath: tests + path).map(Array.init)
            #expect(written == bytes, "\(path) is out of date: run with FURCA_WRITE_LINK_FIXTURES=1")
        }
        for (path, text) in texts {
            #expect(fm.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) } == text,
                    "\(path) is out of date: run with FURCA_WRITE_LINK_FIXTURES=1")
        }
    }
}
