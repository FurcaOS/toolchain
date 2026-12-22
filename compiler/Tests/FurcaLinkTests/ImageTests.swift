import Crypto
import Foundation
import FurcaDriver
import Testing
@testable import FurcaLink
import UForkELF

/// The object of base §10.2, for 64-bit words or (`f`) 32-bit words, built
/// by hand; `debug_key` comes from `ufork.dev`.
func goldenObjects(_ f: WordFormat = .word64) -> TestFiles {
    let quad = Int64(f.quadSize)
    let value: UForkRelocation = f == .word64 ? .value64 : .value32
    func fx(_ n: Int64) -> UInt64 { fixnum(n, f) }
    func op(_ name: String) -> UInt64 { fx(UForkOpcode.codes[name]!) }
    let actorT = ReservedQuad.actorT.rawValue, pairT = ReservedQuad.pairT.rawValue
    let typeT = ReservedQuad.typeT.rawValue, nilW = ReservedQuad.nil_.rawValue

    var dev = TestObject(module: "ufork.dev", format: f)
    dev.symbols = [TestObject.Symbol(name: "ufork.dev::debug_key", section: nil, value: fx(0), type: ELF.sttOBJECT)]

    var hello = TestObject(module: "examples.hello", format: f, imports: [("ufork.dev", dev.interfaceHash)])
    // q0 to q11 of .text.boot; 0 where a relocation fills in the word.
    let text: [[UInt64]] = [
        [instrT, op("msg"), fx(0), 0],
        [instrT, op("push"), 0, 0],
        [instrT, op("dict"), fx(1), 0],
        [instrT, op("dup"), fx(1), 0],
        [instrT, op("typeq"), actorT, 0],
        [instrT, op("if"), 0, 0],
        [instrT, op("push"), 0, 0],
        [instrT, op("end"), fx(-1), undefWord],
        [instrT, op("push"), 0, 0],
        [instrT, op("roll"), fx(2), 0],
        [instrT, op("actor"), fx(0), 0],
        [instrT, op("end"), fx(1), undefWord],
    ]
    var textRelocations: [(word: Int, symbol: String, type: UForkRelocation, addend: Int64)] = []
    for q in [0, 1, 2, 3, 4, 6, 8, 9, 10] {
        textRelocations.append((4 * q + 3, ".text.boot", value, Int64(q + 1) * quad))
    }
    textRelocations += [
        (4 * 1 + 2, "ufork.dev::debug_key", value, 0),
        (4 * 5 + 2, ".text.boot", value, 8 * quad), (4 * 5 + 3, ".text.boot", value, 6 * quad),
        (4 * 6 + 2, ".rodata.boot", value, 0),
        (4 * 8 + 2, "#hello", value, 0),
    ]
    func atom(_ name: String) -> TestObject.Section {
        let section = ".rodata.#" + name
        var words: [UInt64] = [0, 0, undefWord, undefWord]
        var relocations: [(word: Int, symbol: String, type: UForkRelocation, addend: Int64)] = [
            (0, "#:symbol_t", value, 0), (1, section, value, quad),
        ]
        for (i, c) in name.unicodeScalars.enumerated() {
            let last = i == name.unicodeScalars.count - 1
            words += [pairT, fx(Int64(c.value)), last ? nilW : 0, undefWord]
            if !last { relocations.append((4 * (i + 1) + 2, section, value, Int64(i + 2) * quad)) }
        }
        return TestObject.Section(name: section, words: words, relocations: relocations, group: "#" + name)
    }
    hello.sections = [
        TestObject.Section(name: ".text.boot", words: text.flatMap { $0 }, executable: true,
                           relocations: textRelocations),
        TestObject.Section(name: ".rodata.boot", words: [pairT, 0, 0, undefWord],
                           relocations: [(1, "#pattern", value, 0), (2, ".text.boot", value, 6 * quad)]),
        atom("hello"),
        atom("pattern"),
        TestObject.Section(name: ".rodata.#:symbol_t", words: [typeT, fx(1), undefWord, undefWord],
                           group: "#:symbol_t"),
    ]
    hello.symbols = [TestObject.Symbol(name: "examples.hello::boot", section: ".text.boot", size: UInt64(12 * quad))]
    var files = TestFiles()
    files.add(dev)
    files.add(hello)
    return files
}

/// The 45 quads of base §10.4, for 64-bit words.
func goldenROM() -> [UInt8] {
    let f = WordFormat.word64
    func fx(_ n: Int64) -> UInt64 { fixnum(n, f) }
    func op(_ name: String) -> UInt64 { fx(UForkOpcode.codes[name]!) }
    let pairT = ReservedQuad.pairT.rawValue, nilW = ReservedQuad.nil_.rawValue
    var quads: [[UInt64]] = LaidOut.reservedROM().map { $0.map { try! f.encode($0) } }
    func k(_ i: UInt64) -> UInt64 { 0x11 + i }
    quads += [
        [instrT, op("dup"), fx(0), k(0)],
        [instrT, op("msg"), fx(0), k(1)],
        [instrT, op("push"), fx(0), k(2)],
        [instrT, op("dict"), fx(1), k(3)],
        [instrT, op("dup"), fx(1), k(4)],
        [instrT, op("typeq"), ReservedQuad.actorT.rawValue, k(5)],
        [instrT, op("if"), k(8), k(6)],
        [instrT, op("push"), 0x1D, k(7)],
        [instrT, op("end"), fx(-1), undefWord],
        [instrT, op("push"), 0x1E, k(9)],
        [instrT, op("roll"), fx(2), k(10)],
        [instrT, op("actor"), fx(0), k(11)],
        [instrT, op("end"), fx(1), undefWord],
        [pairT, 0x24, 0x17, undefWord],
    ]
    func atom(_ at: UInt64, _ name: String) {
        quads.append([0x2C, at + 1, undefWord, undefWord])
        let scalars = Array(name.unicodeScalars)
        for (i, c) in scalars.enumerated() {
            quads.append([pairT, fx(Int64(c.value)), i + 1 < scalars.count ? at + 2 + UInt64(i) : nilW, undefWord])
        }
    }
    atom(0x1E, "hello")
    atom(0x24, "pattern")
    quads.append([ReservedQuad.typeT.rawValue, fx(1), undefWord, undefWord])
    return quads.flatMap { f.bytes($0) }
}

func le(_ bytes: [UInt8], _ at: Int, _ size: Int) -> UInt64 {
    bytes[at..<(at + size)].reversed().reduce(0) { $0 << 8 | UInt64($1) }
}

@Suite("writing images")
struct ImageTests {
    private func request(_ profile: LinkRequest.Profile = .debug, devices: [Int32] = [0], rom: UInt32? = nil)
        -> LinkRequest {
        var r = LinkRequest(output: "hello.elf", kind: .image, target: .os)
        r.root = "examples.hello"
        r.search = ["build"]
        r.profile = profile
        r.devices = devices
        r.rom = rom
        return r
    }

    @Test("the object of base §10.2 links into the image of base §10.4")
    func golden() throws {
        let files = goldenObjects()
        let image = try Linker.link(request()) { files.files[$0] }
        let rom = goldenROM()
        #expect(rom.count == 45 * 32)
        // ELF header and program headers.
        #expect(Array(image[0..<8]) == [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0])
        #expect(le(image, 16, 2) == 2)  // ET_EXEC
        #expect(le(image, 18, 2) == 0x5546)
        #expect(le(image, 24, 8) == 0x200)  // e_entry
        #expect(le(image, 32, 8) == 0x40)  // e_phoff
        #expect(le(image, 64, 4) == 1)  // PT_LOAD
        #expect(le(image, 64 + 8, 8) == 0xc0)
        #expect(le(image, 64 + 32, 8) == 0x5a0)
        #expect(le(image, 120, 4) == 4)  // PT_NOTE
        #expect(le(image, 120 + 8, 8) == 0x660)
        // The segment.
        #expect(Array(image[0xc0..<(0xc0 + rom.count)]) == rom)
        #expect(Array(image[(0xc0 + 16 * 32)..<(0xc0 + 17 * 32)]) ==
                [0x0B, 0, 0, 0, 0, 0, 0, 0, 0x16, 0, 0, 0, 0, 0, 0, 0x80,
                 0, 0, 0, 0, 0, 0, 0, 0x80, 0x11, 0, 0, 0, 0, 0, 0, 0])
        #expect(Array(image[(0xc0 + 0x17 * 32)..<(0xc0 + 0x18 * 32)]) ==
                [0x0B, 0, 0, 0, 0, 0, 0, 0, 0x02, 0, 0, 0, 0, 0, 0, 0x80,
                 0x1D, 0, 0, 0, 0, 0, 0, 0, 0x18, 0, 0, 0, 0, 0, 0, 0])
        // Sections and symbols.
        let file = try ELFFile(bytes: image)
        #expect(file.sections.map(\.name) == ["", ".rom", ".note.gnu.build-id", ".note.furca", ".symtab", ".strtab",
                                              ".shstrtab"])
        #expect(file.section(named: ".rom")?.offset == 0xc0)
        #expect(file.section(named: ".rom")?.data == rom)
        #expect(file.section(named: ".note.gnu.build-id")?.offset == 0x660)
        let boot = try #require(file.symbols.first { $0.name == "examples.hello::boot" })
        #expect(boot.value == 0x220)
        #expect(boot.size == 0x180)
        #expect(boot.sectionIndex == 1)
        #expect(file.symbols.first { $0.name == "#hello" }?.value == 0x1E * 32)
        // The notes.
        let notes = try file.notes(file.section(named: ".note.furca")!)
        #expect(notes.map(\.type) == [UFork.ntTarget, UFork.ntDevices])
        #expect(notes[0].descriptor == [3, 0, 0, 0, 0xff, 0xff, 0xff, 0xff])
        #expect(notes[1].descriptor == [0, 0, 0, 0])
        let id = try file.notes(file.section(named: ".note.gnu.build-id")!)
        #expect(id.first?.owner == "GNU")
        var covered: [UInt8] = [1, 0x46, 0x55, 0, 0, 0, 0] + notes[0].descriptor + notes[1].descriptor
        covered += rom
        #expect(id.first?.descriptor == Array(SHA256.hash(data: covered)))
    }

    @Test("a release image has the same segment and no symbol table")
    func release() throws {
        let files = goldenObjects()
        let debug = try ELFFile(bytes: Linker.link(request(.debug)) { files.files[$0] })
        let releaseBytes = try Linker.link(request(.release)) { files.files[$0] }
        let release = try ELFFile(bytes: releaseBytes)
        #expect(release.sections.map(\.name) == ["", ".rom", ".note.gnu.build-id", ".note.furca", ".shstrtab"])
        #expect(release.symbols.isEmpty)
        #expect(release.section(named: ".rom")?.data == debug.section(named: ".rom")?.data)
        let target = try release.notes(release.section(named: ".note.furca")!)[0].descriptor
        #expect(target[1] == 1)  // the profile: the only difference that enters the build id
        // Two links give the same bytes.
        #expect(try Linker.link(request(.release)) { files.files[$0] } == releaseBytes)
    }

    @Test("the compiled hello links, keeping boot and the atoms only")
    func compiled() throws {
        let build = try scratchDirectory("image-compiled")
        _ = try compileHello(into: build)
        var r = request()
        r.search = [build]
        let file = try ELFFile(bytes: Linker.link(r, read: readFile))
        let names = Set(file.symbols.map(\.name))
        #expect(names.isSuperset(of: ["examples.hello::boot", "#hello", "#pattern", "#:symbol_t"]))
        #expect(!names.contains { $0.hasPrefix("ufork.dev") })
        #expect(file.symbols.first { $0.name == "examples.hello::boot" }?.value == 0x220)
    }

    @Test("the checks: ROM capacity, custom types, cycles, typed imports")
    func checks() throws {
        func errors(_ files: TestFiles, _ r: LinkRequest) -> [String] {
            do {
                _ = try Linker.link(r) { files.files[$0] }
                return []
            } catch {
                return error.errors.map(\.message)
            }
        }
        #expect(errors(goldenObjects(), request(rom: 40)) == ["the image needs 45 quads, but the ROM of the target has 40"])

        var m = TestObject(module: "m")
        m.symbols = [TestObject.Symbol(name: "m::boot", section: ".text.boot"),
                     TestObject.Symbol(name: "m::list", section: ".rodata.data", type: ELF.sttOBJECT)]
        let pairT = ReservedQuad.pairT.rawValue
        m.sections = [
            TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit, executable: true,
                               relocations: [(2, ".rodata.data", .value64, 0), (3, ".text.boot", .value64, 32)]),
            // A quad whose T is the pair q0 (not a type), and a list whose last pair points back to its first.
            TestObject.Section(name: ".rodata.data",
                               words: [pairT, fixnum(1), 0, undefWord, pairT, fixnum(2), 0, undefWord,
                                       0, undefWord, undefWord, undefWord],
                               relocations: [(2, ".rodata.data", .value64, 32), (6, ".rodata.data", .value64, 0),
                                             (8, ".rodata.data", .value64, 0)]),
        ]
        var files = TestFiles()
        files.add(m)
        var r = request(devices: [])
        r.root = "m"
        #expect(errors(files, r) == ["quad ^0015: its T field ^0013 is not a type",
                                     "the list at ^0013 is a cycle through ^0013"])
    }

    @Test("a typed import whose constant has another type")
    func typedImport() throws {
        var lib = TestObject(module: "lib")
        lib.symbols = [TestObject.Symbol(name: "lib::key", section: nil, value: ReservedQuad.true_.rawValue,
                                         type: ELF.sttOBJECT)]
        var main = TestObject(module: "main", imports: [("lib", lib.interfaceHash)])
        main.symbols = [TestObject.Symbol(name: "main::boot", section: ".text.boot")]
        main.sections = [TestObject.Section(name: ".text.boot", words: [instrT, fixnum(2), 0, 0] + endCommit,
                                            executable: true,
                                            relocations: [(2, "lib::key", .value64, 0), (3, ".text.boot", .value64, 32)])]
        var files = TestFiles()
        files.add(lib)
        files.add(main)
        // The builder writes no typed names, so add one by hand to the imports section.
        var r = request(devices: [])
        r.root = "main"
        let c = try CollectedObjects.collect(root: "main", search: ["build"], format: .word64) { files.files[$0] }
        var collection = c
        collection.objects[1].typedNames = [LinkObject.TypedName(symbol: "lib::key", type: "Fixnum")]
        let t = try SymbolTable(collection)
        let kept = try KeptSections.collect(t, rootModule: "main")
        let laid = try LaidOut.layOut(t, kept: kept, format: .word64)
        #expect(throws: LinkErrors([LinkError("main imports lib::key as Fixnum, but it is not a fixnum")])) {
            try ImageChecks.run(laid, table: t, rom: nil)
        }
    }
}

/// Runs the `furca` executable that `swift build` made beside the tests.
func furcaTool(_ arguments: [String], in directory: String) throws -> (status: Int32, stderr: String) {
    let candidates = Bundle.allBundles.filter { $0.bundlePath.hasSuffix(".xctest") }
        .map { $0.bundleURL.deletingLastPathComponent().appendingPathComponent("furca").path }
        + [repositoryRoot + "/compiler/.build/debug/furca"]
    let executable = try #require(candidates.first { FileManager.default.isExecutableFile(atPath: $0) },
                                  "the furca executable is not built")
    let process = Process()
    let errors = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = URL(fileURLWithPath: directory)
    process.standardError = errors
    process.standardOutput = Pipe()
    try process.run()
    let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, stderr)
}

@Suite("furca link")
struct LinkCommandTests {
    @Test("exit statuses 0, 1 and 2")
    func statuses() throws {
        let dir = try scratchDirectory("link-command")
        _ = try compileHello(into: dir + "/build")
        func run(_ request: String) throws -> (status: Int32, stderr: String) {
            try request.write(toFile: dir + "/request.txt", atomically: true, encoding: .utf8)
            return try furcaTool(["link", "request.txt"], in: dir)
        }
        let base = "output hello.elf\nkind image\ntarget os\nsearch build\ndevices 0\n"
        let ok = try run(base + "root examples.hello\n")
        #expect(ok.status == 0, "\(ok.stderr)")
        #expect(FileManager.default.fileExists(atPath: dir + "/hello.elf"))
        try FileManager.default.removeItem(atPath: dir + "/hello.elf")

        let missing = try run(base + "root examples.nothing\n")
        #expect(missing.status == 1)
        #expect(missing.stderr == "furca link: no object for the module examples.nothing in the search directories\n")
        #expect(!FileManager.default.fileExists(atPath: dir + "/hello.elf"))

        let js = try run("output hello.elf\nkind image\ntarget js\nroot examples.hello\n")
        #expect(js.status == 2)
        #expect(js.stderr == "furca link: stage 0 links static os images only, not 'target js'\n")
        let library = try run("output a.so\nkind library\ntarget os\nmodule examples.hello\n")
        #expect(library.status == 2)
        let bad = try run(base + "entry boot\n")
        #expect(bad.status == 2)
        #expect(bad.stderr.contains("furca link: request:6: unknown directive 'entry'"))
    }
}
