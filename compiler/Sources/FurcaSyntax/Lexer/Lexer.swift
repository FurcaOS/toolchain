/// Splits a source file into tokens (grammar §3), taking the longest token
/// at each position. Whitespace, line breaks and comments are skipped;
/// they only set `Token.followsLineBreak`. Errors go to the diagnostic
/// engine, and the lexer continues after them.
public struct Lexer {
    public let file: SourceFile
    private let text: [Unicode.Scalar]
    private var position = 0
    /// Offsets of `file.issues`, which `DiagnosticEngine.report(issuesOf:)`
    /// reports, so the lexer does not report them again.
    private let issueOffsets: Set<Int>

    public init(file: SourceFile) {
        self.file = file
        self.text = file.scalars
        self.issueOffsets = Set(file.issues.map(\.offset))
    }

    /// All tokens of the file, ending with `.endOfFile`.
    public static func tokenize(_ file: SourceFile, diagnostics: inout DiagnosticEngine) -> [Token] {
        var lexer = Lexer(file: file)
        var tokens: [Token] = []
        while true {
            let token = lexer.next(diagnostics: &diagnostics)
            tokens.append(token)
            if token.kind == .endOfFile { return tokens }
        }
    }

    /// The name that an identifier token spells: its text, or for a
    /// quoted identifier the text between the backticks.
    public func name(of token: Token) -> String {
        switch token.kind {
        case .quotedId:
            file.text((token.range.lowerBound + 1)..<(token.range.upperBound - 1))
        default:
            file.text(token.range)
        }
    }

    public mutating func next(diagnostics: inout DiagnosticEngine) -> Token {
        let followsLineBreak = skipTrivia(diagnostics: &diagnostics)
        let start = position
        guard let c = peek() else {
            return Token(.endOfFile, start..<start, followsLineBreak: followsLineBreak)
        }
        let kind: TokenKind
        switch c {
        case "a"..."z", "_":
            kind = lexLowerIdentifier()
        case "A"..."Z":
            advanceWhile(isIdentChar)
            kind = .upperId
        case "`":
            kind = lexQuotedIdentifier(diagnostics: &diagnostics)
        case "0"..."9", "'", "\"", "#":
            kind = lexLiteral(diagnostics: &diagnostics)
        default:
            kind = lexOperatorOrPunctuator()
                ?? unexpectedCharacter(c, diagnostics: &diagnostics)
        }
        return Token(kind, start..<position, followsLineBreak: followsLineBreak)
    }

    // MARK: Trivia

    /// Skips whitespace, line breaks and comments; returns whether a line
    /// break was among them.
    private mutating func skipTrivia(diagnostics: inout DiagnosticEngine) -> Bool {
        var sawLineBreak = false
        while let c = peek() {
            switch c {
            case " ", "\t":
                position += 1
            case "\n", "\r":
                position += 1
                sawLineBreak = true
            case "/" where peek(1) == "/":
                advanceWhile { $0 != "\n" && $0 != "\r" }
            case "/" where peek(1) == "*":
                if skipBlockComment(diagnostics: &diagnostics) { sawLineBreak = true }
            default:
                return sawLineBreak
            }
        }
        return sawLineBreak
    }

    /// Skips a block comment and the comments nested in it (grammar §3.2);
    /// returns whether it spans a line break.
    private mutating func skipBlockComment(diagnostics: inout DiagnosticEngine) -> Bool {
        let start = position
        var depth = 0
        var sawLineBreak = false
        while let c = peek() {
            if c == "/" && peek(1) == "*" {
                depth += 1
                position += 2
            } else if c == "*" && peek(1) == "/" {
                depth -= 1
                position += 2
                if depth == 0 { return sawLineBreak }
            } else {
                if c == "\n" || c == "\r" { sawLineBreak = true }
                position += 1
            }
        }
        diagnostics.error("unterminated block comment", in: file, at: start..<(start + 2))
        return sawLineBreak
    }

    // MARK: Identifiers and keywords

    private mutating func lexLowerIdentifier() -> TokenKind {
        let start = position
        advanceWhile(isIdentChar)
        if position - start == 1 && text[start] == "_" {
            return .punct(.underscore)
        }
        if let keyword = Keyword(rawValue: file.text(start..<position)) {
            return .keyword(keyword)
        }
        return .lowerId
    }

    /// `` `name` `` with printable ASCII other than the backtick (§3.4).
    private mutating func lexQuotedIdentifier(diagnostics: inout DiagnosticEngine) -> TokenKind {
        let start = position
        position += 1
        advanceWhile { (0x20...0x7E).contains($0.value) && $0 != "`" }
        guard peek() == "`" else {
            diagnostics.error(
                "unterminated quoted identifier; a quoted identifier holds printable ASCII and ends with '`'",
                in: file, at: start..<position)
            return .invalid
        }
        position += 1
        if position - start == 2 {
            diagnostics.error("empty quoted identifier", in: file, at: start..<position)
            return .invalid
        }
        return .quotedId
    }

    // MARK: Literals

    /// Literals come with grammar §3.5 (task group 6).
    private mutating func lexLiteral(diagnostics: inout DiagnosticEngine) -> TokenKind {
        let start = position
        position += 1
        diagnostics.error("literals are not supported yet", in: file, at: start..<position)
        return .invalid
    }

    // MARK: Operators and punctuators

    /// The spellings of operators and punctuators, longest first, so the
    /// first match is the longest (`>>>=` before `>>>`, `>>=` and `>>`).
    private static let symbols: [(spelling: [Unicode.Scalar], kind: TokenKind)] = {
        let all = Operator.allCases.map { ($0.rawValue, TokenKind.op($0)) }
            + Punctuator.allCases.filter { $0 != .underscore }.map { ($0.rawValue, TokenKind.punct($0)) }
        return all
            .map { (Array($0.0.unicodeScalars), $0.1) }
            .sorted { $0.0.count > $1.0.count }
    }()

    private mutating func lexOperatorOrPunctuator() -> TokenKind? {
        for (spelling, kind) in Self.symbols where matches(spelling) {
            position += spelling.count
            return kind
        }
        return nil
    }

    private mutating func unexpectedCharacter(
        _ c: Unicode.Scalar, diagnostics: inout DiagnosticEngine
    ) -> TokenKind {
        let start = position
        position += 1
        // Forbidden characters and ill-formed UTF-8 are reported as issues
        // of the source file already.
        guard !issueOffsets.contains(start) else { return .invalid }
        let shown = (0x21...0x7E).contains(c.value) ? "'\(c)'" : c.codePointNotation
        let hint = c.properties.isAlphabetic ? "; names are ASCII-only" : ""
        diagnostics.error("unexpected character \(shown)\(hint)", in: file, at: start..<position)
        return .invalid
    }

    // MARK: Scanning

    private func peek(_ ahead: Int = 0) -> Unicode.Scalar? {
        position + ahead < text.count ? text[position + ahead] : nil
    }

    private func matches(_ spelling: [Unicode.Scalar]) -> Bool {
        guard position + spelling.count <= text.count else { return false }
        return text[position..<(position + spelling.count)].elementsEqual(spelling)
    }

    private mutating func advanceWhile(_ predicate: (Unicode.Scalar) -> Bool) {
        while let c = peek(), predicate(c) { position += 1 }
    }

    private func isIdentChar(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "a"..."z", "A"..."Z", "0"..."9", "_": true
        default: false
        }
    }
}
