@testable import FurcaSyntax

/// Parses `text`; returns the dump of the module and the rendered
/// diagnostics.
func parse(_ text: String) -> (dump: String, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    return (ASTDumper.dump(module), diagnostics.diagnostics.map(\.message))
}

/// Parses `text` with one parser rule, such as `{ $0.parseType() }`, and
/// checks that the rule takes all of it (up to the inserted `;`).
func parse<Node>(_ text: String, with rule: (inout Parser) -> Node) -> (dump: String, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var parser = Parser(file: file, diagnostics: DiagnosticEngine())
    let node = rule(&parser)
    parser.skipSemicolons()
    if !parser.atEnd {
        parser.errorExpected("the end of the input")
    }
    return (ASTDumper.dump(node), parser.diagnostics.diagnostics.map(\.message))
}

func parseType(_ text: String) -> (dump: String, errors: [String]) {
    parse(text) { $0.parseType() }
}

func parsePattern(_ text: String) -> (dump: String, errors: [String]) {
    parse(text) { $0.parsePattern() }
}
