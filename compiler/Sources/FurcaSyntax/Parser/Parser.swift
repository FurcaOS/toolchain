/// A recursive-descent parser for grammar §4, over the tokens of the lexer
/// after semicolon insertion. It always returns a tree; syntax errors go to
/// the diagnostics and leave `.error` nodes or skipped text behind.
public struct Parser {
    let file: SourceFile
    var tokens: [Token]
    var index = 0
    var ids = NodeIDGenerator()
    /// Interface mode (object format §5.7): functions, methods and handlers may omit their bodies.
    var bodiesOptional = false
    var diagnostics: DiagnosticEngine
    /// The end of the last token taken, for node ranges.
    var lastEnd = 0
    /// The start of the token of the last error, so that one bad token
    /// gives one error and not one per rule that trips over it.
    var lastErrorStart = -1
    /// The token index where the last recovery stopped.
    var recoveredAt = -1

    init(file: SourceFile, diagnostics: DiagnosticEngine) {
        self.file = file
        self.diagnostics = diagnostics
        self.tokens = SemicolonInsertion.apply(Lexer.tokenize(file, diagnostics: &self.diagnostics))
    }

    /// Parses a source file as a module (grammar §4.1). Its node IDs start
    /// at `nodeIDBase`.
    public static func parse(_ file: SourceFile, nodeIDBase: UInt32 = 0, bodiesOptional: Bool = false,
                             diagnostics: inout DiagnosticEngine) -> Module {
        var parser = Parser(file: file, diagnostics: diagnostics)
        parser.ids = NodeIDGenerator(base: nodeIDBase)
        parser.bodiesOptional = bodiesOptional
        let module = parser.parseModule()
        diagnostics = parser.diagnostics
        return module
    }

    // MARK: Token cursor

    var current: Token { tokens[index] }

    /// The token `offset` places ahead, or the end of the file.
    func peek(_ offset: Int = 1) -> Token {
        tokens[min(index + offset, tokens.count - 1)]
    }

    func at(_ kind: TokenKind) -> Bool {
        current.kind == kind
    }

    func at(_ keyword: Keyword) -> Bool {
        current.kind == .keyword(keyword)
    }

    func at(_ punct: Punctuator) -> Bool {
        current.kind == .punct(punct)
    }

    func at(_ op: Operator) -> Bool {
        current.kind == .op(op)
    }

    var atEnd: Bool { current.kind == .endOfFile }

    @discardableResult
    mutating func advance() -> Token {
        let token = current
        if token.kind != .endOfFile {
            index += 1
            lastEnd = token.range.upperBound
        }
        return token
    }

    /// Takes the current token if it is of `kind`.
    @discardableResult
    mutating func eat(_ kind: TokenKind) -> Token? {
        at(kind) ? advance() : nil
    }

    @discardableResult mutating func eat(_ keyword: Keyword) -> Token? { eat(.keyword(keyword)) }
    @discardableResult mutating func eat(_ punct: Punctuator) -> Token? { eat(.punct(punct)) }
    @discardableResult mutating func eat(_ op: Operator) -> Token? { eat(.op(op)) }

    /// Takes the current token if it is of `kind`; otherwise reports
    /// "expected `what`" and takes nothing.
    @discardableResult
    mutating func expect(_ kind: TokenKind, _ what: String) -> Token? {
        if let token = eat(kind) { return token }
        errorExpected(what)
        return nil
    }

    @discardableResult
    mutating func expect(_ punct: Punctuator) -> Token? {
        expect(.punct(punct), "'\(punct.rawValue)'")
    }

    @discardableResult
    mutating func expect(_ keyword: Keyword) -> Token? {
        expect(.keyword(keyword), "'\(keyword.rawValue)'")
    }

    mutating func skipSemicolons() {
        while eat(.semicolon) != nil {}
    }

    // MARK: Ranges and identifiers

    /// The start of the next node.
    var start: Int { current.range.lowerBound }

    /// From `start` to the end of the last token taken.
    func range(from start: Int) -> SourceRange {
        SourceRange(start, max(start, lastEnd))
    }

    mutating func makeID() -> NodeID { ids.make() }

    /// The name of an identifier token; quoted names without backticks.
    func name(of token: Token) -> String {
        switch token.kind {
        case .quotedId:
            file.text((token.range.lowerBound + 1)..<(token.range.upperBound - 1))
        default:
            file.text(token.range)
        }
    }

    func ident(_ token: Token) -> Ident {
        Ident(name(of: token), SourceRange(token.range))
    }

    var atIdentifier: Bool {
        switch current.kind {
        case .lowerId, .upperId, .quotedId: true
        default: false
        }
    }

    /// `Identifier`: a `LowerId`, `UpperId` or `QuotedId`. Declarations
    /// take their names with it, so that semantic analysis can report a
    /// name of the wrong case (grammar §6 rule 1) and the parse goes on.
    mutating func parseIdentifier(_ what: String = "a name") -> Ident? {
        guard atIdentifier else {
            errorExpected(what)
            return nil
        }
        return ident(advance())
    }

    mutating func parseLowerId(_ what: String) -> Ident? {
        guard at(.lowerId) else {
            errorExpected(what)
            return nil
        }
        return ident(advance())
    }

    mutating func parseUpperId(_ what: String) -> Ident? {
        guard at(.upperId) else {
            errorExpected(what)
            return nil
        }
        return ident(advance())
    }

    // MARK: Diagnostics

    mutating func error(_ message: String, at range: Range<Int>) {
        guard range.lowerBound != lastErrorStart else { return }
        lastErrorStart = range.lowerBound
        diagnostics.error(message, in: file, at: range)
    }

    /// "expected `what`, found …" at the current token. An invalid token
    /// has an error of its own already.
    mutating func errorExpected(_ what: String) {
        if at(.invalid) {
            lastErrorStart = current.range.lowerBound
            return
        }
        error("expected \(what), found \(describe(current))", at: current.range)
    }

    func describe(_ token: Token) -> String {
        switch token.kind {
        case .punct(.semicolon) where SemicolonInsertion.isInserted(token): "end of line"
        case .endOfFile: "end of file"
        case .lowerId, .upperId, .quotedId: "name '\(name(of: token))'"
        case .keyword(let keyword): "keyword '\(keyword.rawValue)'"
        case .op(let op): "'\(op.rawValue)'"
        case .punct(let punct): "'\(punct.rawValue)'"
        case .integer: "integer literal"
        case .character: "character literal"
        case .string: "string literal"
        case .symbol: "symbol '\(file.text(token.range))'"
        case .invalid: "invalid token"
        }
    }

    // MARK: Recovery

    /// Skips to the end of the current statement or declaration: past the
    /// next `;`, or up to the `}` of the enclosing block, at the bracket
    /// depth where the statement starts; grammar §4 separates statements
    /// and declarations by `;`. `openBrackets` counts the brackets that the
    /// statement has opened before the error, such as the `{` of an import
    /// list. A body in braces that opens and closes here ends the skip, for
    /// a declaration such as `fn f() { … }` with no `;` after it.
    ///
    /// A second call at the position where the last one stopped does
    /// nothing, so a rule that recovers by itself and its caller do not
    /// both skip a statement.
    mutating func synchronize(openBrackets: Int = 0) {
        guard index != recoveredAt else { return }
        defer { recoveredAt = index }
        var depth = openBrackets
        while !atEnd {
            switch current.kind {
            case .punct(.leftParen), .punct(.leftBracket), .punct(.leftBrace):
                depth += 1
            case .punct(.rightParen), .punct(.rightBracket):
                depth = max(0, depth - 1)
            case .punct(.rightBrace):
                if depth == 0 { return }  // the end of the enclosing block
                depth -= 1
                if depth == 0 && openBrackets == 0 {
                    advance()
                    return
                }
            case .punct(.semicolon) where depth == 0:
                advance()
                return
            default:
                break
            }
            advance()
        }
    }
}
