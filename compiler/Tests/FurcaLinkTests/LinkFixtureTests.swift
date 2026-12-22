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
    static let layoutExpected = repositoryRoot + "/link/tests/lib/layout_test.expected"
    static let checkExpected = repositoryRoot + "/link/tests/lib/check_test.expected"
    static let imageExpected = repositoryRoot + "/link/tests/lib/image_test.expected"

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

    /// The cases of layout and relocation, below fixtures/layout/<name>: the
    /// same module for each word format, with value, tag and plain
    /// relocations to quads, absolute symbols and tag blocks; a tag out of
    /// the fixnums of 16-bit words; and relocations that fail.
    static func layoutCases() -> [CollectCase] {
        func dir(_ name: String) -> String { "fixtures/layout/" + name }
        func relocations(_ f: WordFormat) -> TestObject {
            func fix(_ n: Int64) -> UInt64 { fixnum(n, f) }
            let q = Int64(f.quadSize)
            let value = f.valueRelocation, tag = f.tagRelocation
            let plain: UForkRelocation = switch f { case .word16: .none; case .word32: .abs32; case .word64: .abs64 }
            var m = TestObject(module: "m", format: f)
            m.tags = [("m::P#tags", 3, nil), ("m::F#tags", 2, 0)]
            m.symbols = [
                TestObject.Symbol(name: "m::boot", section: ".text.boot"),
                TestObject.Symbol(name: "m::k", section: nil, value: fix(7), type: ELF.sttOBJECT),
            ]
            m.sections = [
                TestObject.Section(name: ".text.boot", words: [instrT, fix(2), 0, 0, instrT, fix(15), fix(1), undefWord],
                                   executable: true,
                                   relocations: [(2, ".rodata.boot", value, 0), (3, ".text.boot", value, q)]),
                TestObject.Section(name: ".rodata.boot",
                                   words: [ReservedQuad.pairT.rawValue, 0, 0, 0, ReservedQuad.pairT.rawValue, 0, 0, undefWord],
                                   relocations: [(1, "m::P#tags", tag, 2), (2, ".text.boot", plain, 8), (3, "m::k", value, 0),
                                                 (5, "m::P#tags", plain, 1), (6, "m::k", plain, 5)]),
                TestObject.Section(name: ".text.unused", words: [instrT, fix(15), fix(1), undefWord], executable: true),
            ]
            return m
        }
        var tag16 = TestObject(module: "m", format: .word16)
        tag16.tags = [("m::High#tags", 600, 16000)]
        tag16.symbols = [TestObject.Symbol(name: "m::boot", section: ".text.boot")]
        tag16.sections = [TestObject.Section(name: ".text.boot",
                                             words: [instrT, fixnum(2, .word16), 0, 0, instrT, fixnum(15, .word16),
                                                     fixnum(1, .word16), undefWord],
                                             executable: true,
                                             relocations: [(2, "m::High#tags", .tag16, 100), (3, "m::High#tags", .tag16, 500)])]
        var bad = TestObject(module: "m")
        bad.tags = [("m::T#tags", 1, nil)]
        bad.symbols = [
            TestObject.Symbol(name: "m::boot", section: ".text.boot"),
            TestObject.Symbol(name: "m::k", section: nil, value: fixnum(7), type: ELF.sttOBJECT),
        ]
        bad.sections = [TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit,
                                           executable: true,
                                           relocations: [(2, ".text.boot", .value64, 8), (2, ".text.boot", .value32, 0),
                                                         (2, "m::k", .value64, 3), (2, ".text.boot", .tag64, 0),
                                                         (2, "m::T#tags", .value64, 0), (2, "m::k", .tag64, 0),
                                                         (8, ".text.boot", .abs64, 0), (3, ".text.boot", .value64, -576),
                                                         (3, ".text.boot", .value64, 64)])]
        return [
            CollectCase(name: "relocs64", objects: [relocations(.word64)], root: "m", search: [dir("relocs64")]),
            CollectCase(name: "relocs32", objects: [relocations(.word32)], root: "m", search: [dir("relocs32")],
                        format: .word32),
            CollectCase(name: "relocs16", objects: [relocations(.word16)], root: "m", search: [dir("relocs16")],
                        format: .word16),
            CollectCase(name: "tag16", objects: [tag16], root: "m", search: [dir("tag16")], format: .word16),
            CollectCase(name: "bad", objects: [bad], root: "m", search: [dir("bad")]),
        ]
    }

    /// What stage 0 lays out for each case: the first quad of each kept
    /// section, the size and entry, and the ROM quad by quad in hex; or the
    /// errors.
    static func layoutText() throws -> String {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var lines: [String] = []
        let cases = [CollectCase(name: "dropped", root: "t.main", search: ["fixtures/gc/dropped"])] + layoutCases()
        for c in cases {
            do {
                let collected = try CollectedObjects.collect(root: c.root, search: c.search, format: c.format) { files[$0] }
                var t = try SymbolTable(collected)
                try t.placeTags()
                let kept = try KeptSections.collect(t, rootModule: c.root)
                let laid = try LaidOut.layOut(t, kept: kept, format: c.format)
                for ref in kept.sections {
                    let o = t.collection.objects[ref.object]
                    lines.append("\(c.name): at \(o.module)\(o.file.sections[ref.section].name) \(laid.address[ref]!)")
                }
                lines.append("\(c.name): quads \(laid.quads) entry \(laid.entry)")
                let q = c.format.quadSize
                for i in 0..<Int(laid.quads) {
                    lines.append("\(c.name): quad \(i) " + hex(Array(laid.rom[(i * q)..<((i + 1) * q)])))
                }
            } catch {
                lines += error.errors.map { "\(c.name): \($0.message)" }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The cases of the image checks, below fixtures/check/<name>: a custom
    /// type, an arity, a list and a dictionary that are cycles; typed
    /// imports of the wrong kind. The ROM capacity is checked with the
    /// golden objects and a ROM of 40 quads.
    static func checkCases() -> [CollectCase] {
        func dir(_ name: String) -> String { "fixtures/check/" + name }
        let pairT = ReservedQuad.pairT.rawValue, dictT = ReservedQuad.dictT.rawValue
        let typeT = ReservedQuad.typeT.rawValue, nilWord = ReservedQuad.nil_.rawValue
        var m = TestObject(module: "m")
        m.symbols = [TestObject.Symbol(name: "m::boot", section: ".text.boot")]
        m.sections = [
            TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit, executable: true,
                               relocations: [(2, ".rodata.data", .value64, 0), (3, ".text.boot", .value64, 32)]),
            // q0, q1: a list whose last pair points back to its first; q2: a
            // quad whose T is the pair q0; q3: a type of one field; q4: a
            // quad of that type with a second field; q5: a dictionary that
            // refers to itself.
            TestObject.Section(name: ".rodata.data",
                               words: [pairT, fixnum(1), 0, undefWord, pairT, fixnum(2), 0, undefWord,
                                       0, undefWord, undefWord, undefWord,
                                       typeT, fixnum(1), undefWord, undefWord,
                                       0, fixnum(5), fixnum(6), undefWord,
                                       dictT, fixnum(1), fixnum(2), 0],
                               relocations: [(2, ".rodata.data", .value64, 32), (6, ".rodata.data", .value64, 0),
                                             (8, ".rodata.data", .value64, 0), (16, ".rodata.data", .value64, 96),
                                             (23, ".rodata.data", .value64, 160)]),
        ]
        var lib = TestObject(module: "lib")
        lib.tags = [("lib::T#tags", 1, nil)]
        lib.symbols = [
            TestObject.Symbol(name: "lib::key", section: nil, value: ReservedQuad.true_.rawValue, type: ELF.sttOBJECT),
            TestObject.Symbol(name: "lib::empty", section: nil, value: nilWord, type: ELF.sttOBJECT),
            TestObject.Symbol(name: "lib::one", section: nil, value: fixnum(1), type: ELF.sttOBJECT),
            TestObject.Symbol(name: "lib::nums", section: ".rodata.nums", type: ELF.sttOBJECT),
            TestObject.Symbol(name: "lib::bad", section: ".rodata.bad", type: ELF.sttOBJECT),
            TestObject.Symbol(name: "lib::unused", section: ".rodata.unused", type: ELF.sttOBJECT),
        ]
        lib.sections = [
            TestObject.Section(name: ".rodata.nums", words: [pairT, fixnum(1), 0, undefWord, pairT, fixnum(2), nilWord, undefWord],
                               relocations: [(2, ".rodata.nums", .value64, 32)]),
            TestObject.Section(name: ".rodata.bad", words: [pairT, undefWord, nilWord, undefWord]),
            TestObject.Section(name: ".rodata.unused", words: [pairT, undefWord, nilWord, undefWord]),
        ]
        var main = TestObject(module: "main", imports: [("lib", lib.interfaceHash)])
        main.typed = [("lib::key", "Fixnum"), ("lib::one", "Fixnum"), ("lib::nums", "Fixnum"), ("lib::empty", "[Fixnum]"),
                      ("lib::key", "[Fixnum]"), ("lib::nums", "[Fixnum]"), ("lib::bad", "[Fixnum]"),
                      ("lib::unused", "[Fixnum]"), ("lib::T#tags", "[Fixnum]"), ("lib::key", "Bool")]
        main.symbols = [TestObject.Symbol(name: "main::boot", section: ".text.boot")]
        main.sections = [TestObject.Section(name: ".text.boot",
                                            words: [instrT, fixnum(2), 0, 0, instrT, fixnum(2), 0, 0] + endCommit,
                                            executable: true,
                                            relocations: [(2, "lib::nums", .value64, 0), (3, ".text.boot", .value64, 32),
                                                          (6, "lib::bad", .value64, 0), (7, ".text.boot", .value64, 64)])]
        return [
            CollectCase(name: "types", objects: [m], root: "m", search: [dir("types")]),
            CollectCase(name: "typed", objects: [lib, main], root: "main", search: [dir("typed")]),
        ]
    }

    /// What stage 0's checks find for each case, or "ok" with the size of the
    /// image.
    static func checkText() throws -> String {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var lines: [String] = []
        let cases = [(CollectCase(name: "capacity", root: "examples.hello", search: ["fixtures/golden"]), UInt32?(40)),
                     (CollectCase(name: "golden", root: "examples.hello", search: ["fixtures/golden"]), UInt32?(45))]
            + checkCases().map { ($0, UInt32?.none) }
        for (c, rom) in cases {
            do {
                let collected = try CollectedObjects.collect(root: c.root, search: c.search, format: c.format) { files[$0] }
                var t = try SymbolTable(collected)
                try t.placeTags()
                let kept = try KeptSections.collect(t, rootModule: c.root)
                let laid = try LaidOut.layOut(t, kept: kept, format: c.format)
                try ImageChecks.run(laid, table: t, rom: rom)
                lines.append("\(c.name): ok \(laid.quads) quads")
            } catch {
                lines += error.errors.map { "\(c.name): \($0.message)" }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Compiled objects for the images: the Fibonacci program for `os`
    /// below fixtures/fib, and hello for `js` and `fpga` below
    /// fixtures/hello32 and fixtures/hello16.
    static func compiledObjects() throws -> [(path: String, bytes: [UInt8])] {
        var result: [(String, [UInt8])] = []
        let tests = repositoryRoot + "/link/tests"
        for (dir, target, files) in [("fib", Target.os, ["examples/fib.furca", "examples/program.furca"]),
                                     ("hello32", Target.js, ["examples/hello.furca"]),
                                     ("hello16", Target.fpga, ["examples/hello.furca"])] {
            let build = try scratchDirectory("fixtures-" + dir)
            try compile("ufork/dev.furca", base: repositoryRoot + "/link", into: build, target: target)
            for file in files { try compile(file, base: tests, into: build, target: target) }
            for file in ["ufork/dev.furca"] + files {
                let relative = String(file.dropLast(".furca".count)) + ".o"
                result.append(("fixtures/\(dir)/" + relative, readFile(build + "/" + relative)!))
            }
        }
        return result
    }

    /// The images the Furca linker must reproduce: a name, the search
    /// directory, the root, the target, the profile and the devices.
    static let imageCases: [(name: String, search: String, root: String, target: LinkRequest.Target,
                             profile: LinkRequest.Profile, devices: [Int32])] = [
        ("golden-debug", "fixtures/golden", "examples.hello", .os, .debug, [0]),
        ("golden-release", "fixtures/golden", "examples.hello", .os, .release, [0]),
        ("fib", "fixtures/fib", "examples.program", .os, .debug, [0, 1]),
        ("hello32", "fixtures/hello32", "examples.hello", .js, .debug, [0]),
        ("hello16", "fixtures/hello16", "examples.hello", .fpga, .release, []),
    ]

    /// The map of an image, as furca.link.mapfile writes it.
    static func mapText(_ t: SymbolTable, _ kept: KeptSections, _ laid: LaidOut) -> String {
        let q = UInt64(laid.format.quadSize)
        func name(_ ref: SectionRef) -> String {
            let o = t.collection.objects[ref.object]
            return o.module + " " + o.file.sections[ref.section].name
        }
        var lines = ["kept sections: address, quads, module and section, referrer"]
        for ref in kept.sections {
            let size = t.collection.objects[ref.object].file.sections[ref.section].size / q
            lines.append("  \(laid.address[ref]!) \(size) \(name(ref)) " + (kept.referrer[ref].map { "from " + name($0) } ?? "root"))
        }
        lines.append("dropped sections: quads, module and section")
        for (o, object) in t.collection.objects.enumerated() {
            for (i, section) in object.file.sections.enumerated() {
                let ref = SectionRef(object: o, section: i)
                guard object.isQuadSection(i), laid.address[ref] == nil else { continue }
                lines.append("  \(section.size / q) \(name(ref))" + (t.discarded.contains(ref) ? " (a discarded copy)" : ""))
            }
        }
        lines.append("tag blocks: base, size, name")
        for b in t.blocks { lines.append("  \(b.base) \(b.size) \(b.name)" + (b.fixed ? " fixed" : "")) }
        return lines.map { $0 + "\n" }.joined()
    }

    /// Stage 0's images, by path below link/tests, and what the Furca test
    /// prints: that each image is the same, then each map.
    static func images() throws -> (files: [(path: String, bytes: [UInt8])], text: String) {
        var files: [String: [UInt8]] = [:]
        for (path, bytes) in try fixtureFiles() { files[path] = bytes }
        var out: [(String, [UInt8])] = []
        var lines: [String] = []
        var maps: [String] = []
        for c in imageCases {
            let format: WordFormat = switch c.target { case .js, .rust: .word32; case .fpga: .word16; case .os: .word64 }
            var r = LinkRequest(output: c.name + ".elf", kind: .image, target: c.target)
            r.root = c.root
            r.search = [c.search]
            r.profile = c.profile
            r.devices = c.devices
            let collected = try CollectedObjects.collect(root: c.root, search: r.search, format: format) { files[$0] }
            var t = try SymbolTable(collected)
            try t.placeTags()
            let kept = try KeptSections.collect(t, rootModule: c.root)
            let laid = try LaidOut.layOut(t, kept: kept, format: format)
            try ImageChecks.run(laid, table: t, rom: nil)
            let symbols = c.profile == .debug ? Linker.imageSymbols(t, kept: kept, laid: laid) : []
            let image = ImageWriter.write(laid, request: r, symbols: symbols)
            out.append(("fixtures/images/\(c.name).elf", image))
            lines.append("\(c.name): the same \(image.count) bytes")
            maps += mapText(t, kept, laid).split(separator: "\n").map { "\(c.name): map: \($0)" }
        }
        lines.append("golden-release: two links give the same bytes")
        return (out, (lines + maps).joined(separator: "\n") + "\n")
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
        result += try compiledObjects()
        for c in checkCases() {
            for o in c.objects {
                result.append(("fixtures/check/\(c.name)/" + CollectedObjects.relativePath(of: o.module), o.bytes()))
            }
        }
        for c in layoutCases() {
            for o in c.objects {
                result.append(("fixtures/layout/\(c.name)/" + CollectedObjects.relativePath(of: o.module), o.bytes()))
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
        let golden32 = goldenObjects(.word32).files
        result += [
            ("golden32/examples/hello.o", golden32["build/examples/hello.o"]!),
            ("golden32/ufork/dev.o", golden32["build/ufork/dev.o"]!),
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
        let images = try Self.images()
        let files = try Self.fixtureFiles() + images.files
        let dumps = try Self.objects().map { try Self.dump($0.path, $0.bytes) }.joined()
        let texts = [(Self.expected, dumps), (Self.collectExpected, try Self.collectText()),
                     (Self.symbolsExpected, try Self.symbolsText()), (Self.gcExpected, try Self.gcText()),
                     (Self.layoutExpected, try Self.layoutText()),
                     (Self.checkExpected, try Self.checkText()),
                     (Self.imageExpected, images.text)]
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
