import FurcaSyntax

/// The options of semantic analysis.
public struct SemaOptions: Sendable {
    /// The width of a fixnum on the target: 31 on the Rust/WASM virtual
    /// machine (32-bit words), 63 on 64-bit words, 15 on 16-bit cores
    /// (grammar §3.5).
    public var fixnumBits: Int

    public init(fixnumBits: Int = 31) {
        self.fixnumBits = fixnumBits
    }
}

/// The entry point of semantic analysis.
public enum Sema {
    /// Resolves the names of `module`, rejects the constructs outside the
    /// core subset and checks types; the tables go into one model.
    public static func analyze(_ module: Module, file: SourceFile,
                               imports: [String: ImportedModule] = [:],
                               options: SemaOptions = SemaOptions(),
                               diagnostics: inout DiagnosticEngine) -> SemanticModel {
        var resolver = Resolver(file: file, importedModules: imports, diagnostics: diagnostics)
        resolver.resolveModule(module)
        var subset = SubsetChecker(file: file, model: resolver.model, diagnostics: resolver.diagnostics)
        subset.check(module)
        var checker = Checker(model: resolver.model, file: file, fixnumBits: options.fixnumBits,
                              diagnostics: subset.diagnostics)
        checker.check(module)
        diagnostics = checker.diagnostics
        return checker.model
    }
}
