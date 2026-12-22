import Foundation
import FurcaDriver
import FurcaTestSupport
import Testing
import UForkELF

/// A temporary directory that a test writes sources and objects into.
struct Workspace {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("furca-driver-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func path(_ relative: String) -> String { root.appendingPathComponent(relative).path }

    func write(_ relative: String, _ text: String) throws -> String {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Driver")
struct DriverTests {
    @Test("the pipeline writes the object of a module")
    func compiles() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        var options = CompileOptions(input: try ws.write("examples/hello.furca", try Fixtures.hello.text()), target: .js)
        options.moduleName = "examples.hello"
        options.outputDirectory = ws.path("out")
        let result = Driver.compile(options)
        #expect(result.status == 0, "\(result.diagnostics)")
        #expect(result.written == [ws.path("out/hello.o")])
        let file = try ELFFile(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("out/hello.o")))))
        #expect(file.symbols.contains { $0.name == "examples.hello::boot" })
    }

    @Test("literals are checked against the fixnums of the target", arguments: [
        (Target.os, "16#3FFF_FFFF_FFFF_FFFF", ""),
        (.os, "16#4000_0000_0000_0000", "the literal does not fit a 63-bit fixnum (rule 10)"),
        (.js, "16#7FFF_FFFF", "the literal does not fit a 31-bit fixnum (rule 10)"),
        (.js, "16#3FFF_FFFF", ""),
        (.fpga, "20000", "the literal does not fit a 15-bit fixnum (rule 10)"),
    ])
    func fixnumWidth(_ target: Target, _ literal: String, _ message: String) throws {
        let ws = try Workspace()
        defer { ws.remove() }
        var options = CompileOptions(input: try ws.write("big.furca", "export const big = \(literal)"), target: target)
        options.outputDirectory = ws.path("out")
        let result = Driver.compile(options)
        #expect(result.status == (message.isEmpty ? 0 : 1))
        #expect(message.isEmpty ? result.diagnostics.isEmpty : result.diagnostics.contains(message), "\(result.diagnostics)")
    }

    @Test("an import is found as a/b/c.o on the search path, with its interface hash recorded")
    func importSearch() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        var lib = CompileOptions(input: try ws.write("src/lib/values.furca", "export fn twice(x: Fixnum) -> Fixnum { x * 2 }"), target: .js)
        lib.moduleName = "lib.values"
        lib.outputDirectory = ws.path("build/lib")
        #expect(Driver.compile(lib).status == 0)
        var user = CompileOptions(input: try ws.write("src/user.furca", "import { twice } from lib.values\nexport fn four() -> Fixnum { twice(2) }"), target: .js)
        user.moduleName = "user"
        user.outputDirectory = ws.path("build")
        user.searchPaths = [ws.path("missing"), ws.path("build")]
        let result = Driver.compile(user)
        #expect(result.status == 0, "\(result.diagnostics)")
        let libObject = Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("build/lib/values.o"))))
        let (hash, _) = try InterfaceReader.interface(ofObject: libObject)
        let userFile = try ELFFile(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("build/user.o")))))
        var r = FieldReader(order: .little, bytes: try #require(userFile.section(named: ".furca.imports")).data)
        #expect(try r.uleb() == 1)
        #expect(try r.str() == "lib.values")
        #expect(try r.u8() == 0)
        #expect(try r.raw(32) == hash)
    }

    @Test("a selector of an imported actor refers to the tag block of the actor's module")
    func importedActorTags() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        var lib = CompileOptions(input: try ws.write("src/lib/cell.furca", """
            export actor Cell(value: Fixnum) {
                on read() -> Fixnum { value }
            }
            """), target: .os)
        lib.moduleName = "lib.cell"
        lib.outputDirectory = ws.path("build/lib")
        #expect(Driver.compile(lib).status == 0)
        var user = CompileOptions(input: try ws.write("src/user.furca", """
            import { Cell } from lib.cell
            boot(caps) {
                let c = create Cell(1)
                let v = await c.read()
            }
            """), target: .os)
        user.moduleName = "user"
        user.outputDirectory = ws.path("build")
        user.searchPaths = [ws.path("build")]
        let result = Driver.compile(user)
        #expect(result.status == 0, "\(result.diagnostics)")
        let file = try ELFFile(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("build/user.o")))))
        #expect(file.symbols.contains { $0.name == "lib.cell::Cell#tags" })
        #expect(!file.symbols.contains { $0.name == "user::Cell#tags" })
    }

    @Test("a missing import is reported with the searched directories")
    func missingImport() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        var options = CompileOptions(input: try ws.write("main.furca", "import { Cell } from examples.cell\nboot(caps) { }"), target: .js)
        options.moduleName = "main"
        options.outputDirectory = ws.path("out")
        options.searchPaths = [ws.path("a"), ws.path("b")]
        let result = Driver.compile(options)
        #expect(result.status == 1)
        #expect(result.written.isEmpty)
        #expect(result.diagnostics.contains("the module 'examples.cell' was not found: no 'examples/cell.o' in \(ws.path("a")), \(ws.path("b"))"),
                "\(result.diagnostics)")
        #expect(!FileManager.default.fileExists(atPath: ws.path("out")))
    }
}
