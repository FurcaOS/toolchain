import Foundation
import FurcaIR
import FurcaSema
import FurcaSyntax
import UForkELF

/// The target of a build; it decides the word format (object format §2).
public enum Target: String, Sendable, CaseIterable {
    case js, rust, fpga, os

    public var format: WordFormat {
        switch self {
        case .js, .rust: .word32
        case .fpga: .word16
        case .os: .word64
        }
    }
}

public struct CompileOptions: Sendable {
    public var input: String
    public var target: Target
    public var profile: BuildProfile = .debug
    public var outputDirectory = "."
    public var emitIR = false
    /// The module name; by default the input path without its extension,
    /// with `.` for `/`, such as `examples.hello`.
    public var moduleName: String?
    /// The directories of `-I`, searched in order.
    public var searchPaths: [String] = []

    public init(input: String, target: Target) {
        self.input = input
        self.target = target
    }
}

public struct CompileResult: Sendable {
    /// 0 on success, 1 when the module has errors (or an import is missing).
    public var status: Int32
    /// The rendered diagnostics, for standard error.
    public var diagnostics: String
    /// The files written, in order.
    public var written: [String]
}

/// The compiler pipeline: read, parse, check, lower, write.
public struct Driver {
    let options: CompileOptions

    public init(options: CompileOptions) {
        self.options = options
    }

    public static func compile(_ options: CompileOptions) -> CompileResult {
        Driver(options: options).run()
    }

    var moduleName: String {
        if let name = options.moduleName { return name }
        var path = options.input
        if path.hasPrefix("./") { path.removeFirst(2) }
        if path.hasSuffix(".furca") { path.removeLast(".furca".count) }
        return path.split(separator: "/").joined(separator: ".")
    }

    var baseName: String {
        String(moduleName.split(separator: ".").last ?? Substring(moduleName))
    }

    /// A loaded import: its interface parsed for semantic analysis.
    struct LoadedImport {
        var imported: ImportedModule
        var hash: [UInt8]
    }

    func run() -> CompileResult {
        var diagnostics = DiagnosticEngine()
        guard let data = FileManager.default.contents(atPath: options.input) else {
            return CompileResult(status: 1, diagnostics: "\(options.input): error: cannot read the file\n", written: [])
        }
        let file = SourceFile(name: options.input, bytes: Array(data))
        diagnostics.report(issuesOf: file)
        let module = Parser.parse(file, diagnostics: &diagnostics)

        var loaded: [String: LoadedImport] = [:]
        var files = [file]
        loadImports(of: module, file: file, into: &loaded, files: &files, diagnostics: &diagnostics)

        let imports = loaded.mapValues(\.imported)
        // A fixnum is a word without its fixnum bit (grammar §3.5).
        let model = Sema.analyze(module, file: file, imports: imports,
                                 options: SemaOptions(fixnumBits: options.target.format.bits - 1),
                                 diagnostics: &diagnostics)
        guard !diagnostics.hasErrors else {
            return CompileResult(status: 1, diagnostics: diagnostics.rendered(files: files), written: [])
        }

        let ir = Lowering.lower(module, model: model, file: file)
        var objectOptions = ObjectOptions(moduleName: moduleName, format: options.target.format,
                                          profile: options.profile, source: file.text(0..<file.scalars.count))
        for entry in ir.imports {
            if let found = loaded[entry.src] {
                objectOptions.imports[entry.name] = ObjectImport(name: entry.src, isSrc: false, interfaceHash: found.hash)
            }
        }
        objectOptions.typedImports = ObjectOptions.typedImports(of: module, file: file)
        objectOptions.interface = InterfacePrinter.interface(of: module, file: file)

        var outputs: [(path: String, bytes: [UInt8])] = []
        do {
            let object = try ObjectWriter.write(ir, options: objectOptions)
            outputs.append((output("\(baseName).o"), object))
        } catch {
            return CompileResult(status: 1, diagnostics: "\(options.input): error: \(error)\n", written: [])
        }
        if options.emitIR {
            let json = IRJSONWriter(module: ir, file: file, options: .init(debug: options.profile == .debug)).write()
            outputs.append((output("\(baseName).ir.json"), Array(json.utf8)))
        }
        do {
            try FileManager.default.createDirectory(atPath: options.outputDirectory, withIntermediateDirectories: true)
            for out in outputs {
                try Data(out.bytes).write(to: URL(fileURLWithPath: out.path))
            }
        } catch {
            return CompileResult(status: 1, diagnostics: "error: cannot write the output: \(error)\n", written: [])
        }
        return CompileResult(status: 0, diagnostics: diagnostics.rendered(files: files), written: outputs.map(\.path))
    }

    func output(_ name: String) -> String {
        (options.outputDirectory as NSString).appendingPathComponent(name)
    }

    /// The object of an imported package path `a.b.c`: `a/b/c.o` in the
    /// first directory of the search path that has it.
    public static func findObject(_ path: String, in searchPaths: [String]) -> String? {
        let relative = path.split(separator: ".").joined(separator: "/") + ".o"
        for directory in searchPaths {
            let candidate = (directory as NSString).appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Loads the interfaces of the Furca modules that `module` imports by
    /// package path, and theirs in turn.
    func loadImports(of module: Module, file: SourceFile, into loaded: inout [String: LoadedImport],
                     files: inout [SourceFile], diagnostics: inout DiagnosticEngine) {
        for decl in module.imports {
            let path: PackagePath
            switch decl.kind {
            case .package(let p): path = p
            case .items(_, .package(let p)), .module(_, .package(let p)): path = p
            default: continue
            }
            let name = path.segments.map(\.name).joined(separator: ".")
            guard loaded[name] == nil else { continue }
            guard let objectPath = Self.findObject(name, in: options.searchPaths) else {
                let searched = options.searchPaths.isEmpty ? "no directories (use -I)" : options.searchPaths.joined(separator: ", ")
                diagnostics.error("the module '\(name)' was not found: no '\(name.split(separator: ".").joined(separator: "/")).o' in \(searched)",
                                  in: file, at: path.range.start..<path.range.end)
                continue
            }
            do {
                let bytes = Array(FileManager.default.contents(atPath: objectPath) ?? Data())
                let (hash, interface) = try InterfaceReader.interface(ofObject: bytes)
                let imported = InterfaceReader.importedModule(name: name, interface: interface,
                                                              nodeIDBase: UInt32(loaded.count + 1) << 24,
                                                              diagnostics: &diagnostics)
                loaded[name] = LoadedImport(imported: imported, hash: hash)
                files.append(imported.file)
                loadImports(of: imported.module, file: imported.file, into: &loaded, files: &files, diagnostics: &diagnostics)
            } catch {
                diagnostics.error("cannot import '\(name)' from '\(objectPath)': \(error)", in: file,
                                  at: path.range.start..<path.range.end)
            }
        }
    }
}
