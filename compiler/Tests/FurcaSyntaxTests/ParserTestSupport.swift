@testable import FurcaSyntax

/// Parses `text`; returns the dump of the module and the rendered
/// diagnostics.
func parse(_ text: String) -> (dump: String, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    return (ASTDumper.dump(module), diagnostics.diagnostics.map(\.message))
}
