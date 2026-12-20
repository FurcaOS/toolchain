import Foundation
import FurcaDriver
import FurcaTestSupport
import Testing
import UForkELF

@Suite("Objects: golden and format tests")
struct ObjectGoldenTests {
    @Test("hello.o for a 32-bit target matches object format §10.2")
    func hello32() throws {
        let file = try object(try Fixtures.hello.text())
        #expect(!file.header.is64 && file.header.order == .little && file.header.type == ELF.etREL)
        #expect(file.header.machine == 0x5546 && file.header.flags == 0 && file.header.entry == 0)
        let rows = file.sections.dropFirst().map { ($0.name, $0.type, $0.flags) }
        let expected: [(String, UInt32, UInt64)] = [
            (".group", ELF.shtGROUP, 0), (".group", ELF.shtGROUP, 0), (".group", ELF.shtGROUP, 0),
            (".text.boot", ELF.shtPROGBITS, ELF.shfALLOC | ELF.shfEXECINSTR),
            (".rela.text.boot", ELF.shtRELA, ELF.shfINFOLINK),
            (".rodata.boot", ELF.shtPROGBITS, ELF.shfALLOC),
            (".rela.rodata.boot", ELF.shtRELA, ELF.shfINFOLINK),
            (".rodata.#hello", ELF.shtPROGBITS, ELF.shfALLOC | ELF.shfGROUP),
            (".rela.rodata.#hello", ELF.shtRELA, ELF.shfINFOLINK | ELF.shfGROUP),
            (".rodata.#pattern", ELF.shtPROGBITS, ELF.shfALLOC | ELF.shfGROUP),
            (".rela.rodata.#pattern", ELF.shtRELA, ELF.shfINFOLINK | ELF.shfGROUP),
            (".rodata.#:symbol_t", ELF.shtPROGBITS, ELF.shfALLOC | ELF.shfGROUP),
            (".note.furca", ELF.shtNOTE, 0),
            (".furca.imports", UFork.shtImports, 0),
            (".furca.interface", UFork.shtInterface, 0),
            (".symtab", ELF.shtSYMTAB, 0), (".strtab", ELF.shtSTRTAB, 0), (".shstrtab", ELF.shtSTRTAB, 0),
        ]
        #expect(rows.count == expected.count)
        for (row, want) in zip(rows, expected) {
            #expect(row.0 == want.0 && row.1 == want.1 && row.2 == want.2, "\(row.0)")
        }
        func size(_ name: String) -> UInt64? { file.section(named: name)?.size }
        #expect(file.sections[1...3].map(\.size) == [0x0c, 0x0c, 0x08])
        #expect(size(".rodata.boot") == 0x10)
        #expect(size(".rela.rodata.boot") == 0x18)
        #expect(size(".rodata.#hello") == 0x60)
        #expect(size(".rela.rodata.#hello") == 0x48)
        #expect(size(".rodata.#pattern") == 0x80)
        #expect(size(".rela.rodata.#pattern") == 0x60)
        #expect(size(".rodata.#:symbol_t") == 0x10)
        // The compiler's translation has 17 instructions (notes I3).
        #expect(size(".text.boot") == 17 * 16)
        #expect(size(".rela.text.boot") == 19 * 12)

        let named = file.symbols.filter { !$0.name.isEmpty }
        let symbolRows = named.map { s in
            "\(s.name) \(s.value) \(s.size) \(s.type) \(s.binding) \(s.sectionIndex == 0 ? "UND" : file.sections[Int(s.sectionIndex)].name)"
        }
        #expect(symbolRows == [
            "examples.hello::boot 0 272 2 1 .text.boot",
            "#hello 0 96 1 2 .rodata.#hello",
            "#pattern 0 128 1 2 .rodata.#pattern",
            "#:symbol_t 0 16 1 2 .rodata.#:symbol_t",
            "https://ufork.org/lib/dev.asm::debug_key 0 0 0 1 UND",
        ])
        let sectionSymbols = file.symbols.filter { $0.type == ELF.sttSECTION }.map { file.sections[Int($0.sectionIndex)].name }
        #expect(sectionSymbols == [".text.boot", ".rodata.boot", ".rodata.#hello", ".rodata.#pattern"])
    }

    static func readelf() -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = path.split(separator: ":").map(String.init) + ["/opt/homebrew/opt/llvm/bin", "/usr/local/opt/llvm/bin"]
        for directory in directories {
            for name in ["llvm-readelf", "readelf"] {
                let url = URL(fileURLWithPath: directory).appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: url.path) { return url }
            }
        }
        return nil
    }

    @Test("16-bit and 64-bit objects read back with readelf, or the test reader", arguments: [WordFormat.word16, .word64])
    func otherFormats(_ format: WordFormat) throws {
        let source = try Fixtures.hello.text()
        var options = ObjectOptions(moduleName: "examples.hello", format: format, profile: .debug, source: source)
        options.producer = "furca 0.1.0"
        let bytes = try ObjectWriter.write(lowerModule(source), options: options)
        let file = try ELFFile(bytes: bytes)
        #expect(WordFormat(header: file.header) == format)
        let q = UInt64(format.quadSize)
        #expect(file.section(named: ".text.boot")?.size == 17 * q)
        #expect(file.section(named: ".rodata.#hello")?.size == 6 * q)
        let relocations = try file.relocationRows(of: ".text.boot")
        #expect(relocations.count == 19)
        #expect(relocations.allSatisfy { $0.type == format.valueRelocation.rawValue && $0.offset % UInt64(format.wordSize) == 0 })

        guard let tool = Self.readelf() else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("furca-golden-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("hello.o")
        try Data(bytes).write(to: path)
        let process = Process()
        let pipe = Pipe()
        process.executableURL = tool
        process.arguments = ["-h", "-S", "-s", "-r", "-n", path.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(output)")
        #expect(output.contains(format.is64 ? "ELF64" : "ELF32"))
        #expect(output.contains(format == .word16 ? "big endian" : "little endian"))
        #expect(output.contains("'.rela.text.boot'") && output.contains("contains 19 entries"))
        #expect(output.contains("examples.hello::boot"))
        #expect(!output.lowercased().contains("warning"), "\(output)")
    }

    @Test("two build directories give the same bytes")
    func reproducible() throws {
        let source = try Fixtures.hello.text()
        var objects: [[UInt8]] = []
        for _ in 0..<2 {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("furca-build-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("examples/hello.furca")
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.write(to: path, atomically: true, encoding: .utf8)
            let text = try String(contentsOf: path, encoding: .utf8)
            let options = ObjectOptions(moduleName: "examples.hello", format: .word32, profile: .debug, source: text)
            objects.append(try ObjectWriter.write(lowerModule(text, name: path.path), options: options))
        }
        #expect(objects[0] == objects[1])
    }
}
