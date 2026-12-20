import FurcaSyntax
@testable import FurcaSema

/// Parses and analyzes `text`; returns the model and the rendered
/// messages of all diagnostics, errors and notes.
func analyze(_ text: String, imports: [String: ImportedModule] = [:]) -> (model: SemanticModel, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    let model = Sema.analyze(module, file: file, imports: imports, diagnostics: &diagnostics)
    return (model, diagnostics.diagnostics.filter { $0.severity == .error }.map(\.message))
}

/// The diagnostics of `text` rendered with positions, for scenario tests.
func rendered(_ text: String) -> String {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    _ = Sema.analyze(module, file: file, diagnostics: &diagnostics)
    return diagnostics.rendered(files: [file])
}
