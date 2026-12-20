import Foundation
import FurcaTestSupport
import Testing
import UForkELF

/// Runs the `furca` executable that `swift build` made beside the tests.
func furca(_ arguments: [String], in directory: String) throws -> (status: Int32, stderr: String) {
    let candidates = Bundle.allBundles.filter { $0.bundlePath.hasSuffix(".xctest") }
        .map { $0.bundleURL.deletingLastPathComponent().appendingPathComponent("furca").path }
        + [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.build/debug/furca").standardized.path]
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

@Suite("Command line")
struct CommandLineTests {
    @Test("a successful compile writes hello.o and exits with 0")
    func success() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        _ = try ws.write("examples/hello.furca", try Fixtures.hello.text())
        let run = try furca(["compile", "examples/hello.furca", "--target", "os"], in: ws.root.path)
        #expect(run.status == 0, "\(run.stderr)")
        let file = try ELFFile(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("hello.o")))))
        #expect(file.header.is64)
        #expect(file.symbols.contains { $0.name == "examples.hello::boot" })
    }

    @Test("a compile error writes no files, exits with 1 and shows file:line:column")
    func compileError() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        _ = try ws.write("hello.furca", "boot(caps) {\n    let x = 1\n    send #hi to cout\n}\n")
        let run = try furca(["compile", "hello.furca", "--target", "js", "--output", "out"], in: ws.root.path)
        #expect(run.status == 1)
        #expect(run.stderr.hasPrefix("hello.furca:3:17: error: undeclared name 'cout'\n    send #hi to cout\n                ^~~~"), "\(run.stderr)")
        #expect(!FileManager.default.fileExists(atPath: ws.path("out")))
    }

    @Test("--emit-ir writes both the object and the IR")
    func emitIR() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        _ = try ws.write("examples/hello.furca", try Fixtures.hello.text())
        let run = try furca(["compile", "examples/hello.furca", "--target", "fpga", "--profile", "release",
                             "--emit-ir", "--output", "build"], in: ws.root.path)
        #expect(run.status == 0, "\(run.stderr)")
        #expect(FileManager.default.fileExists(atPath: ws.path("build/hello.o")))
        let json = try String(contentsOf: URL(fileURLWithPath: ws.path("build/hello.ir.json")), encoding: .utf8)
        #expect(json.hasPrefix("{\n  \"lang\": \"uFork\""))
    }

    @Test("a missing target is a usage error with status 2")
    func missingTarget() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        _ = try ws.write("hello.furca", try Fixtures.hello.text())
        let run = try furca(["compile", "hello.furca"], in: ws.root.path)
        #expect(run.status == 2)
        #expect(run.stderr.contains("a target is required"))
        let bad = try furca(["compile", "hello.furca", "--target", "z80"], in: ws.root.path)
        #expect(bad.status == 2)
    }

    @Test("a two-module program compiles in dependency order")
    func twoModules() throws {
        let ws = try Workspace()
        defer { ws.remove() }
        _ = try ws.write("examples/fib.furca", try Fixture("examples.fib", section: "").text())
        _ = try ws.write("examples/program.furca", """
            import { Fib } from examples.fib
            boot(caps) {
                let out is Actor = caps[0]
                send (out, 10) to create Fib()
            }
            """)
        // The importer first, which fails: the import is not compiled yet.
        let early = try furca(["compile", "examples/program.furca", "--target", "js", "-I", "build", "--output", "build/examples"],
                              in: ws.root.path)
        #expect(early.status == 1)
        #expect(early.stderr.contains("the module 'examples.fib' was not found: no 'examples/fib.o' in build"), "\(early.stderr)")
        let fib = try furca(["compile", "examples/fib.furca", "--target", "js", "--output", "build/examples"], in: ws.root.path)
        #expect(fib.status == 0, "\(fib.stderr)")
        let program = try furca(["compile", "examples/program.furca", "--target", "js", "-I", "build", "--output", "build/examples"],
                                in: ws.root.path)
        #expect(program.status == 0, "\(program.stderr)")
        let file = try ELFFile(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: ws.path("build/examples/program.o")))))
        #expect(file.symbols.contains { $0.name.hasPrefix("examples.fib::") && $0.sectionIndex == ELF.shnUNDEF })
    }
}
