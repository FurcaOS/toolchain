@testable import FurcaSyntax
import FurcaTestSupport

/// Parses `text`; returns the dump of the module and the rendered
/// diagnostics.
func parse(_ text: String) -> (dump: String, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    if diagnostics.hasErrors { ErrorCases.record(text, origin: "parse") }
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

// The rules below record a failing fragment as an error case inside a
// module that puts it where the rule would read it.

func parseType(_ text: String) -> (dump: String, errors: [String]) {
    let result = parse(text) { $0.parseType() }
    if !result.errors.isEmpty { ErrorCases.record("type T = " + text + "\n", origin: "type") }
    return result
}

func parsePattern(_ text: String) -> (dump: String, errors: [String]) {
    let result = parse(text) { $0.parsePattern() }
    if !result.errors.isEmpty {
        ErrorCases.record("fn f(x: Any) {\n    match x { " + text + " => {} }\n}\n", origin: "pattern")
    }
    return result
}

func parseExpression(_ text: String) -> (dump: String, errors: [String]) {
    let result = parse(text) { $0.parseExpression() }
    if !result.errors.isEmpty { ErrorCases.record("fn f() {\n    " + text + "\n}\n", origin: "expression") }
    return result
}

/// Parses `text` as one expression and writes its operators as an
/// S-expression, such as `(+ a (* b c))`; leaves and types are written as
/// their source text, so precedence tests stay one line each.
func shape(_ text: String) -> (shape: String, errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var tree = ""
    let result = parse(text) { parser in
        let expr = parser.parseExpression()
        tree = sExpression(expr, in: file)
        return expr
    }
    return (tree, result.errors)
}

private func sExpression(_ expr: Expr, in file: SourceFile) -> String {
    let s = { sExpression($0, in: file) }
    switch expr.kind {
    case .binary(let op, let left, let right): return "(\(op.rawValue) \(s(left)) \(s(right)))"
    case .unary(let op, let operand): return "(\(op.rawValue) \(s(operand)))"
    case .is(let value, let type): return "(is \(s(value)) \(file.text(type.range.range)))"
    case .paren(let inner): return "(paren \(s(inner)))"
    case .tuple(let elements): return "(tuple \(elements.map(s).joined(separator: " ")))"
    case .list(let elements, let rest):
        return "[" + (elements.map(s) + (rest.map { ["..." + s($0)] } ?? [])).joined(separator: " ") + "]"
    case .dict(let entries):
        return entries.isEmpty ? "[:]" : "[" + entries.map { "\(s($0.key)): \(s($0.value))" }.joined(separator: " ") + "]"
    case .call(let callee, let args):
        let parts = [s(callee)] + args.map { ($0.label.map { "\($0.name): " } ?? "") + s($0.value) }
        return "(call \(parts.joined(separator: " ")))"
    case .member(let target, let name): return "(. \(s(target)) \(name.name))"
    case .index(let target, let key): return "(index \(s(target)) \(s(key)))"
    case .lambda(_, _, .expr(let body)): return "(fn \(s(body)))"
    case .error: return "<error>"
    default: return file.text(expr.range.range)
    }
}
