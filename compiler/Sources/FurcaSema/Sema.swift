import FurcaSyntax

/// The entry point of semantic analysis.
public enum Sema {
    /// Resolves the names of `module` (task group 18). The type checker of
    /// the later groups adds its tables to the same model.
    public static func analyze(_ module: Module, file: SourceFile,
                               imports: [String: ImportedModule] = [:],
                               diagnostics: inout DiagnosticEngine) -> SemanticModel {
        var resolver = Resolver(file: file, importedModules: imports, diagnostics: diagnostics)
        resolver.resolveModule(module)
        diagnostics = resolver.diagnostics
        return resolver.model
    }
}
