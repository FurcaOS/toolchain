import FurcaSema
import FurcaTestSupport
import FurcaSyntax
@testable import FurcaIR

/// Parses, checks and lowers `text`; the errors of the front end are
/// returned so that tests can require none.
func lower(_ text: String, imports: [String: ImportedModule] = [:]) -> (module: IRModule, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    let model = Sema.analyze(module, file: file, imports: imports, diagnostics: &diagnostics)
    let errors = diagnostics.diagnostics.filter { $0.severity == .error }.map(\.message)
    return (Lowering.lower(module, model: model, file: file), errors)
}

/// The dump of the IR of `text`, which must have no errors.
func dump(_ text: String) -> String {
    let (module, errors) = lower(text)
    precondition(errors.isEmpty, "\(errors)")
    return IRDumper.dump(module)
}

/// The modules that the fixtures import, parsed with node ids of their own.
func fixtureImports() throws -> [String: ImportedModule] {
    var imports: [String: ImportedModule] = [:]
    for (index, name) in ["examples.fib", "std.build"].enumerated() {
        let file = SourceFile(name: name, text: try Fixtures.named(name).text())
        var diagnostics = DiagnosticEngine()
        let module = Parser.parse(file, nodeIDBase: UInt32(index + 1) << 24, diagnostics: &diagnostics)
        imports[name] = ImportedModule(name: name, module: module, file: file)
    }
    return imports
}
