import Foundation
import FurcaDriver
@testable import FurcaLink
import UForkELF

/// The repository root, from this file's path.
let repositoryRoot: String = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { url.deleteLastPathComponent() }  // FurcaLinkTests, Tests, compiler
    return url.path
}()

/// A fresh directory for one test's files.
func scratchDirectory(_ name: String) throws -> String {
    let dir = (NSTemporaryDirectory() as NSString)
        .appendingPathComponent("furca-link-tests-\(ProcessInfo.processInfo.processIdentifier)/\(name)")
    try? FileManager.default.removeItem(atPath: dir)
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}

/// Compiles the module in `file`, a path relative to `base`, for `target`
/// into `build`, at the path of its module (`a/b/c.o` for `a.b.c`), with
/// `build` on the import search path.
@discardableResult
func compile(_ file: String, base: String, into build: String, target: Target = .os,
             profile: BuildProfile = .debug) throws -> String {
    let module = String(file.dropLast(".furca".count)).split(separator: "/").joined(separator: ".")
    let directory = (build as NSString).appendingPathComponent(
        module.split(separator: ".").dropLast().joined(separator: "/"))
    var options = CompileOptions(input: (base as NSString).appendingPathComponent(file), target: target)
    options.moduleName = module
    options.profile = profile
    options.outputDirectory = directory
    options.searchPaths = [build]
    let result = Driver.compile(options)
    guard result.status == 0, let written = result.written.first else {
        throw LinkError("compiling \(file) failed:\n\(result.diagnostics)")
    }
    return written
}

/// Compiles `ufork.dev` and the hello example of `link/tests` into `build`.
func compileHello(into build: String, profile: BuildProfile = .debug) throws -> String {
    let link = (repositoryRoot as NSString).appendingPathComponent("link")
    try compile("ufork/dev.furca", base: link, into: build, profile: profile)
    return try compile("examples/hello.furca", base: (link as NSString).appendingPathComponent("tests"),
                       into: build, profile: profile)
}

func readObject(_ path: String) throws -> LinkObject {
    guard let data = FileManager.default.contents(atPath: path) else { throw LinkError("\(path): cannot read") }
    return try LinkObject(path: path, bytes: Array(data))
}
