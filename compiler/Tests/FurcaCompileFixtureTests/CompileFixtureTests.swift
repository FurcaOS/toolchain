import Foundation
@testable import FurcaDriver
import FurcaIR
import FurcaSema
import FurcaSyntax
import Testing

/// The oracle of the Furca compiler in compile/ (compiler-bootstrap spec,
/// "Agreement on a corpus"): what the Swift compiler makes of the corpus
/// of compile/tests/corpus.txt, stage by stage, and of the error cases of
/// compile/tests/errors.
///
/// With FURCA_WRITE_COMPILE_FIXTURES=1 the test writes:
/// - for each module and each of its targets and profiles, in
///   compile/build/corpus/<target>-<profile>/<root>/: the object and the
///   IR JSON, which are also the objects that later modules import;
/// - for each module, in compile/build/fixtures/<root>/<path>/:
///   `tokens.txt` (the token dump and the lexer's diagnostics), `ast.txt`
///   (the AST dump and the parser's diagnostics), and for each target
///   `<target>.diag` (what `furca compile` prints, and its exit status
///   when it is not 0) and, when the module compiles, `<target>.ir` (the
///   IR dump);
/// - for each error case, in compile/build/fixtures/errors/<target>/:
///   `<name>.render`, the renderer's probe of the file (`renderProbe`),
///   `<name>.tokens.txt` and `<name>.ast.txt`; and
///   compile/build/fixtures/errors/list.txt, the files probed;
/// - compile/build/fixtures/sources.txt: for each corpus module and error
///   case, its file and the prefix of its token and AST fixtures (to which
///   `tokens.txt` and `ast.txt` are appended), both relative to the
///   repository root;
/// - compile/build/fixtures/list.txt, every file written below
///   compile/build;
/// - for each error case compile/tests/errors/<target>/<name>.furca,
///   `<name>.expected` next to it: what `furca compile` prints and its exit
///   status, compiled from the repository root as
///   `compile/tests/errors/<target>/<name>.furca` with
///   `-I compile/build/errors`.
/// These are build products and stay out of git, apart from the error
/// expectations, which are checked: without the variable the test fails
/// when one of them is out of date.
///
/// File names in diagnostics are relative to the repository root, as when
/// `furca compile` runs there.
@Suite("compile fixtures")
struct CompileFixtureTests {
    static let root: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }  // FurcaCompileFixtureTests, Tests, compiler
        return url.path
    }()
    static let build = root + "/compile/build"
    static let errors = root + "/compile/tests/errors"

    /// A module of the corpus.
    struct Entry {
        var root: String
        var module: String
        var targets: [Target]
        var path: String { module.split(separator: ".").joined(separator: "/") }
        var file: String { root + "/" + path + ".furca" }
    }

    static func corpus() throws -> [Entry] {
        let text = try String(contentsOfFile: root + "/compile/tests/corpus.txt", encoding: .utf8)
        var entries: [Entry] = []
        for line in text.split(separator: "\n") {
            let words = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
                .split(separator: " ").map(String.init)
            guard words.count >= 2 else { continue }
            let targets = try words.dropFirst(2).map { word in
                guard let target = Target(rawValue: word) else { throw CocoaError(.formatting) }
                return target
            }
            entries.append(Entry(root: words[0], module: words[1], targets: targets.isEmpty ? [.os] : targets))
        }
        return entries
    }

    /// Text with the repository root left out of the paths it names.
    static func relative(_ text: String) -> String {
        text.replacingOccurrences(of: root + "/", with: "")
    }

    /// What run-tests.sh writes for a command: its output, then its exit
    /// status when it is not 0.
    static func printed(_ result: CompileResult) -> String {
        relative(result.diagnostics) + (result.status == 0 ? "" : "exit status \(result.status)\n")
    }

    /// The token dump and the lexer's diagnostics.
    static func tokens(of file: SourceFile) -> String {
        var diagnostics = DiagnosticEngine()
        diagnostics.report(issuesOf: file)
        let dump = TokenDumper.dump(file, diagnostics: &diagnostics)
        return dump + diagnostics.rendered(files: [file])
    }

    /// The AST dump and the parser's diagnostics.
    static func ast(of file: SourceFile) -> String {
        var diagnostics = DiagnosticEngine()
        diagnostics.report(issuesOf: file)
        let module = Parser.parse(file, diagnostics: &diagnostics)
        return ASTDumper.dump(module) + diagnostics.rendered(files: [file])
    }

    /// The IR dump of the module, as the driver lowers it, or `nil` when it
    /// has errors.
    static func irDump(_ options: CompileOptions, file: SourceFile) -> String? {
        let driver = Driver(options: options)
        var diagnostics = DiagnosticEngine()
        diagnostics.report(issuesOf: file)
        let module = Parser.parse(file, diagnostics: &diagnostics)
        var loaded: [String: Driver.LoadedImport] = [:]
        var files = [file]
        driver.loadImports(of: module, file: file, into: &loaded, files: &files, diagnostics: &diagnostics)
        let model = Sema.analyze(module, file: file, imports: loaded.mapValues(\.imported),
                                 options: SemaOptions(fixnumBits: options.target.format.bits - 1),
                                 diagnostics: &diagnostics)
        guard !diagnostics.hasErrors else { return nil }
        return IRDumper.dump(Lowering.lower(module, model: model, file: file))
    }

    /// Compiles the corpus and writes the generated fixtures; returns the
    /// paths written, relative to compile/build.
    static func writeCorpus() throws -> [String] {
        let fm = FileManager.default
        let entries = try corpus()
        var roots: [String] = []
        for e in entries where !roots.contains(e.root) { roots.append(e.root) }
        try? fm.removeItem(atPath: build + "/corpus")
        try? fm.removeItem(atPath: build + "/fixtures")
        var written: [String] = []
        func write(_ text: String, _ path: String) throws {
            let full = build + "/" + path
            try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: full, atomically: true, encoding: .utf8)
            written.append(path)
        }
        var sources: [String] = []
        for e in entries {
            let fixtures = "fixtures/" + e.root + "/" + e.path
            sources.append(e.file + " compile/build/" + fixtures + "/")
            guard let data = fm.contents(atPath: root + "/" + e.file) else { throw CocoaError(.fileNoSuchFile) }
            let file = SourceFile(name: e.file, bytes: Array(data))
            try write(tokens(of: file), fixtures + "/tokens.txt")
            try write(ast(of: file), fixtures + "/ast.txt")
            for target in e.targets {
                for profile in [BuildProfile.debug, .release] {
                    let corpus = build + "/corpus/\(target.rawValue)-\(profile.rawValue)"
                    var options = CompileOptions(input: root + "/" + e.file, target: target)
                    options.profile = profile
                    options.emitIR = true
                    options.moduleName = e.module
                    options.outputDirectory = corpus + "/" + e.root + "/" + (e.path as NSString).deletingLastPathComponent
                    options.searchPaths = ([e.root] + roots.filter { $0 != e.root }).map { corpus + "/" + $0 }
                    let result = Driver.compile(options)
                    written += result.written.map { String($0.dropFirst(build.count + 1)) }
                    guard profile == .debug else { continue }
                    try write(printed(result), fixtures + "/\(target.rawValue).diag")
                    if result.status == 0, let dump = irDump(options, file: SourceFile(name: e.file, bytes: Array(data))) {
                        try write(dump, fixtures + "/\(target.rawValue).ir")
                    }
                }
            }
        }
        try write(sources.joined(separator: "\n") + "\n", "fixtures/sources.txt")
        // The absolute root, which IR JSON and debug objects name their source by.
        try write(root + "\n", "fixtures/root.txt")
        return written
    }

    /// The source issues of a file, a note `probe N` over each line N but
    /// its first code point, and a warning `end` at the end of the text,
    /// rendered: a check of the decoder, the line table and the renderer.
    static func renderProbe(_ file: SourceFile) -> String {
        var diagnostics = DiagnosticEngine()
        diagnostics.report(issuesOf: file)
        for line in 1...file.lines.count {
            let range = file.lines.range(ofLine: line)
            diagnostics.note("probe \(line)", in: file, at: (range.lowerBound + min(1, range.count))..<range.upperBound)
        }
        diagnostics.warning("end", in: file, at: file.scalars.count..<file.scalars.count)
        return diagnostics.rendered(files: [file])
    }

    /// Writes the renderer's probes of the error cases; returns the paths
    /// written, relative to compile/build.
    static func writeProbes() throws -> [String] {
        let fm = FileManager.default
        var written: [String] = []
        var probed: [String] = []
        for target in Target.allCases {
            let dir = errors + "/" + target.rawValue
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            let out = build + "/fixtures/errors/" + target.rawValue
            try fm.createDirectory(atPath: out, withIntermediateDirectories: true)
            for name in names.sorted() where name.hasSuffix(".furca") {
                let relativePath = "compile/tests/errors/\(target.rawValue)/\(name)"
                guard let data = fm.contents(atPath: root + "/" + relativePath) else { continue }
                let prefix = "fixtures/errors/\(target.rawValue)/" + name.dropLast(".furca".count) + "."
                let file = SourceFile(name: relativePath, bytes: Array(data))
                for (suffix, text) in [("render", renderProbe(file)), ("tokens.txt", tokens(of: file)),
                                       ("ast.txt", ast(of: file))] {
                    try text.write(toFile: build + "/" + prefix + suffix, atomically: true, encoding: .utf8)
                    written.append(prefix + suffix)
                }
                probed.append(relativePath)
            }
        }
        try (probed.joined(separator: "\n") + "\n").write(toFile: build + "/fixtures/errors/list.txt",
                                                            atomically: true, encoding: .utf8)
        let sources = probed.map { path in
            "\(path) compile/build/fixtures/errors/" + path.dropFirst("compile/tests/errors/".count).dropLast("furca".count)
        }
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: build + "/fixtures/sources.txt"))
        handle.seekToEndOfFile()
        handle.write(Data((sources.joined(separator: "\n") + "\n").utf8))
        try handle.close()
        return written + ["fixtures/errors/list.txt"]
    }

    /// The error cases, by target, and what the Swift compiler prints for
    /// each.
    static func errorExpectations() throws -> [(path: String, text: String)] {
        let fm = FileManager.default
        var result: [(String, String)] = []
        for target in Target.allCases {
            let dir = errors + "/" + target.rawValue
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names.sorted() where name.hasSuffix(".furca") {
                let base = String(name.dropLast(".furca".count))
                let relativePath = "compile/tests/errors/\(target.rawValue)/\(name)"
                var options = CompileOptions(input: root + "/" + relativePath, target: target)
                options.moduleName = "compile.tests.errors.\(target.rawValue).\(base)"
                options.outputDirectory = NSTemporaryDirectory() + "furca-compile-fixtures-\(getpid())"
                options.searchPaths = [build + "/errors"]
                result.append((dir + "/" + base + ".expected", printed(Driver.compile(options))))
            }
        }
        return result
    }

    /// Runs `body` on a thread with a stack of 1 GiB: the compiler recurses
    /// deeply on large modules, deeper than a test thread's stack allows.
    static func onLargeStack<T: Sendable>(_ body: @escaping @Sendable () throws -> T) throws -> T {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.result = Result { try body() }
            done.signal()
        }
        thread.stackSize = 1 << 30
        thread.start()
        done.wait()
        return try box.result!.get()
    }

    @Test("the error expectations are up to date; with FURCA_WRITE_COMPILE_FIXTURES=1, the corpus fixtures are written")
    func fixtures() throws {
        let write = ProcessInfo.processInfo.environment["FURCA_WRITE_COMPILE_FIXTURES"] == "1"
        let expectations = try Self.onLargeStack { try Self.errorExpectations() }
        if write {
            let written = try Self.onLargeStack { try Self.writeCorpus() + Self.writeProbes() }
            try (written.joined(separator: "\n") + "\n").write(toFile: Self.build + "/fixtures/list.txt",
                                                                atomically: true, encoding: .utf8)
            for (path, text) in expectations { try text.write(toFile: path, atomically: true, encoding: .utf8) }
        }
        for (path, text) in expectations {
            #expect(FileManager.default.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) } == text,
                    "\(path) is out of date: run with FURCA_WRITE_COMPILE_FIXTURES=1")
        }
    }
}

/// The result of a body that runs on another thread.
private final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}
