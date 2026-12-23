/// The tokens of a source file as text, one per line, for the stage
/// fixtures of the Furca compiler (compile/, `FurcaCompileFixtureTests`).
/// The compiler itself does not use it.
///
///     0..<6 keyword import
///     7..<8 punct {
///     45..<45 punct ; inserted
///     46..<52 keyword export nl
///
/// Each line is the code-point range, the kind and its value, then `nl`
/// when a line break comes before the token. The tokens are those that the
/// parser reads: after semicolon insertion, ending with `eof`.
/// Identifiers and symbols show their name, with every code point outside
/// `!`...`~` as `\u{X}`; integers in decimal; characters and strings as
/// their code points in hex.
public enum TokenDumper {
    public static func dump(_ file: SourceFile, diagnostics: inout DiagnosticEngine) -> String {
        let lexer = Lexer(file: file)
        let tokens = SemicolonInsertion.apply(Lexer.tokenize(file, diagnostics: &diagnostics))
        var out = ""
        for token in tokens {
            out += "\(token.range.lowerBound)..<\(token.range.upperBound) "
            switch token.kind {
            case .lowerId: out += "lower " + escaped(lexer.name(of: token))
            case .upperId: out += "upper " + escaped(lexer.name(of: token))
            case .quotedId: out += "quoted " + escaped(lexer.name(of: token))
            case .keyword(let k): out += "keyword " + k.rawValue
            case .integer(let n): out += "integer \(n)"
            case .character(let c): out += "character " + hex(c)
            case .string(let s): out += "string" + s.map { " " + hex($0) }.joined()
            case .symbol: out += "symbol " + escaped(lexer.name(of: token))
            case .op(let o): out += "op " + o.rawValue
            case .punct(let p):
                out += "punct " + p.rawValue
                if SemicolonInsertion.isInserted(token) { out += " inserted" }
            case .endOfFile: out += "eof"
            case .invalid: out += "invalid"
            }
            if token.followsLineBreak { out += " nl" }
            out += "\n"
        }
        return out
    }

    static func hex(_ c: Unicode.Scalar) -> String {
        String(c.value, radix: 16, uppercase: true)
    }

    static func escaped(_ s: String) -> String {
        s.unicodeScalars.map { $0.value >= 0x21 && $0.value <= 0x7E ? String($0) : "\\u{\(hex($0))}" }.joined()
    }
}
