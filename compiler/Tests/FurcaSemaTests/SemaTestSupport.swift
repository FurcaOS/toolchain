import FurcaSyntax
import FurcaTestSupport
@testable import FurcaSema

/// Parses and analyzes `text`; returns the model and the rendered
/// messages of all diagnostics, errors and notes.
func analyze(_ text: String, imports: [String: ImportedModule] = [:],
             fixnumBits: Int = 31) -> (model: SemanticModel, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    let model = Sema.analyze(module, file: file, imports: imports, options: SemaOptions(fixnumBits: fixnumBits),
                             diagnostics: &diagnostics)
    if diagnostics.hasErrors && imports.isEmpty { ErrorCases.record(text, origin: "sema", fixnumBits: fixnumBits) }
    return (model, diagnostics.diagnostics.filter { $0.severity == .error }.map(\.message))
}

/// The diagnostics of `text` rendered with positions, for scenario tests.
func rendered(_ text: String, fixnumBits: Int = 31) -> String {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    _ = Sema.analyze(module, file: file, options: SemaOptions(fixnumBits: fixnumBits), diagnostics: &diagnostics)
    if diagnostics.hasErrors { ErrorCases.record(text, origin: "sema", fixnumBits: fixnumBits) }
    return diagnostics.rendered(files: [file])
}
