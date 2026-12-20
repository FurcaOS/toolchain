/// Writes a syntax tree as indented text for golden tests, by reflection,
/// so that it follows the node types without code of its own per node.
///
///     Stmt.send 125..<145
///       message: Expr.literal 130..<136 #hello
///       to: Expr.name 140..<145 debug
///
/// A node is shown as `Type.kind range` with its fields below it. A
/// struct without a range (such as `ConstDecl`) shows its fields in place
/// of its parent's kind. `id`s, `nil`s, empty lists and `false` are left
/// out.
public enum ASTDumper {
    public static func dump(_ value: Any) -> String {
        var out = ""
        write(value, label: nil, depth: 0, into: &out)
        return out
    }

    private static func write(_ value: Any, label: String?, depth: Int, into out: inout String) {
        let indent = String(repeating: "  ", count: depth)
        let prefix = indent + (label.map { $0 == "-" ? "- " : "\($0): " } ?? "")
        if let leaf = leafText(value) {
            out += prefix + leaf + "\n"
            return
        }
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .optional:
            if let some = mirror.children.first {
                write(some.value, label: label, depth: depth, into: &out)
            }
        case .collection:
            if let label {
                out += indent + label + ":\n"
            }
            for element in mirror.children {
                write(element.value, label: "-", depth: label == nil ? depth : depth + 1, into: &out)
            }
        case .struct:
            var kindName: String? = nil
            var rangeText: String? = nil
            var fields: [Mirror.Child] = []
            var payload: Any? = nil
            for child in mirror.children {
                switch child.label {
                case "id": continue
                case "range": rangeText = "\(child.value)"
                case "kind": (kindName, payload) = enumCase(child.value)
                default: fields.append(child)
                }
            }
            var header = String(describing: type(of: value))
            if let kindName { header += "." + kindName }
            if let rangeText { header += " " + rangeText }
            let inline = payload.flatMap { inlineText($0, nodeRange: rangeText) }
            if let inline { header += " " + inline }
            out += prefix + header + "\n"
            if let payload, inline == nil {
                writePayload(payload, depth: depth + 1, into: &out)
            }
            writeFields(fields, depth: depth + 1, into: &out)
        case .enum:
            let (name, enumPayload) = enumCase(value)
            if let enumPayload, let inline = inlineText(enumPayload, nodeRange: nil) {
                out += prefix + name + " " + inline + "\n"
            } else {
                out += prefix + name + "\n"
                if let enumPayload { writePayload(enumPayload, depth: depth + 1, into: &out) }
            }
        case .tuple:
            writePayload(value, depth: depth, into: &out)
        default:
            out += prefix + String(describing: value) + "\n"
        }
    }

    /// The associated values of an enum case: a tuple's elements by label,
    /// the fields of a struct without a range, or a single node.
    private static func writePayload(_ payload: Any, depth: Int, into out: inout String) {
        let mirror = Mirror(reflecting: payload)
        switch mirror.displayStyle {
        case .tuple:
            let children = mirror.children.map { child in
                (label: child.label.flatMap { $0.hasPrefix(".") ? nil : $0 }, value: child.value)
            }
            for child in children where !isOmitted(child.value) {
                write(child.value, label: child.label, depth: depth, into: &out)
            }
        case .struct where !mirror.children.contains { $0.label == "range" }:
            writeFields(Array(mirror.children), depth: depth, into: &out)
        default:
            write(payload, label: nil, depth: depth, into: &out)
        }
    }

    private static func writeFields(_ fields: [Mirror.Child], depth: Int, into out: inout String) {
        for field in fields where field.label != "id" && !isOmitted(field.value) {
            write(field.value, label: field.label, depth: depth, into: &out)
        }
    }

    private static func isOmitted(_ value: Any) -> Bool {
        if let bool = value as? Bool { return !bool }
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .optional, .collection: return mirror.children.isEmpty
        default: return false
        }
    }

    /// One line for a payload of leaves: a leaf, or a tuple whose elements
    /// are all leaves. A name at the range of its node shows without range.
    private static func inlineText(_ payload: Any, nodeRange: String?) -> String? {
        if let ident = payload as? Ident, "\(ident.range)" == nodeRange {
            return ident.name
        }
        if let leaf = leafText(payload) { return leaf }
        let mirror = Mirror(reflecting: payload)
        guard mirror.displayStyle == .tuple else { return nil }
        var parts: [String] = []
        for child in mirror.children where !isOmitted(child.value) {
            guard let leaf = leafText(child.value) else { return nil }
            let label = child.label.flatMap { $0.hasPrefix(".") ? nil : $0 }
            parts.append(label.map { "\($0): \(leaf)" } ?? leaf)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The name and associated values of an enum case.
    private static func enumCase(_ value: Any) -> (String, Any?) {
        guard let child = Mirror(reflecting: value).children.first, let name = child.label else {
            return (String(describing: value), nil)
        }
        return (name, child.value)
    }

    /// One-line text for leaves: names, literals, operators, numbers and
    /// enum cases without associated values.
    private static func leafText(_ value: Any) -> String? {
        switch value {
        case let ident as Ident:
            return "\(ident.name) @\(ident.range)"
        case let string as String:
            return string.debugDescription
        case let range as SourceRange:
            return range.description
        case let literal as Literal:
            return literalText(literal)
        case let op as Operator:
            return "'\(op.rawValue)'"
        case let op as UnaryOperator:
            return "'\(op.rawValue)'"
        case is Bool, is Int, is UInt64:
            return "\(value)"
        default:
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .enum && mirror.children.isEmpty {
                return String(describing: value)
            }
            return nil
        }
    }

    private static func literalText(_ literal: Literal) -> String {
        switch literal {
        case .integer(let magnitude, let negative): (negative ? "-" : "") + "\(magnitude)"
        case .character(let scalar): "'\(scalar.escaped(asASCII: true))'"
        case .string(let scalars): "\"" + scalars.map { $0.escaped(asASCII: true) }.joined() + "\""
        case .symbol(let name): "#\(name)"
        case .bool(let value): "\(value)"
        case .nil: "nil"
        case .undef: "undef"
        }
    }
}
