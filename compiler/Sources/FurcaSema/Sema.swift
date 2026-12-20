import FurcaSyntax

/// The entry point of semantic analysis.
public enum Sema {
    /// Resolves the names of `module` and rejects the constructs outside the
    /// core subset; the type checker adds its tables to the same model.
    public static func analyze(_ module: Module, file: SourceFile,
                               imports: [String: ImportedModule] = [:],
                               diagnostics: inout DiagnosticEngine) -> SemanticModel {
        var resolver = Resolver(file: file, importedModules: imports, diagnostics: diagnostics)
        resolver.resolveModule(module)
        var subset = SubsetChecker(file: file, model: resolver.model, diagnostics: resolver.diagnostics)
        subset.check(module)
        diagnostics = subset.diagnostics
        return resolver.model
    }
}
