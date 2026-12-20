/// Blocks and statements (grammar §4.7), and the entry points `boot` and
/// `test` (§4.6).
extension Parser {
    /// `'{' ';'* ( Statement ( ';'+ Statement )* ';'* )? '}'`. No `;` is
    /// inserted before `}` (§3.3), so the last statement may end there.
    mutating func parseBlock(_ what: String = "'{'") -> Block {
        let start = start
        let id = makeID()
        guard expect(.punct(.leftBrace), what) != nil else {
            return Block(id: id, range: range(from: start), statements: [])
        }
        var statements: [Stmt] = []
        skipSemicolons()
        while !at(.rightBrace) && !atEnd {
            let before = index
            statements.append(parseStatement())
            if at(.semicolon) {
                skipSemicolons()
            } else if !at(.rightBrace) {
                errorExpected("a line break or ';' after the statement")
                synchronize()
                skipSemicolons()
            }
            if index == before { advance() }
        }
        expect(.rightBrace)
        return Block(id: id, range: range(from: start), statements: statements)
    }

    /// A statement of grammar §4.7, or a local function.
    mutating func parseStatement() -> Stmt {
        let start = start
        let id = makeID()
        let kind: Stmt.Kind
        switch current.kind {
        case .keyword(.let):
            advance()
            let pattern = parsePattern()
            let type = eat(.colon) != nil ? parseType() : nil
            expect(.op(.assign), "'=' and the value")
            kind = .let(pattern, type: type, value: parseInitializer())
        case .keyword(.var):
            advance()
            guard let name = parseIdentifier("the name of the variable") else { return failed(start, id) }
            let type = eat(.colon) != nil ? parseType() : nil
            expect(.op(.assign), "'=' and the initial value")
            kind = .var(name, type: type, value: parseInitializer())
        case .lowerId where Self.isAssignment(peek()):
            let target = ident(advance())
            guard case .op(let op) = advance().kind else { preconditionFailure() }
            let value = parseExpression()
            if Self.isAssignment(current) {
                error("assignments do not chain; an assignment is a statement, not a value", at: current.range)
            }
            kind = .assign(target: target, op: op, value: value)
        case .keyword(.return):
            advance()
            kind = .return(atStatementEnd ? nil : parseExpression())
        case .keyword(.break):
            advance()
            kind = .break
        case .keyword(.continue):
            advance()
            kind = .continue
        case .keyword(.send):
            advance()
            let message = parseExpression()
            let to = eat(.to) != nil ? parseExpression() : nil
            let via = eat(.via) != nil ? parseExpression() : nil
            kind = .send(message: message, to: to, via: via)
        case .keyword(.emit):
            advance()
            guard let name = parseLowerId("the name of an event") else { return failed(start, id) }
            guard expect(.punct(.leftParen), "'(' and the arguments of the event") != nil else {
                return failed(start, id)
            }
            let args = parseArguments()
            guard expect(.punct(.rightParen), "',' or ')'") != nil else { return failed(start, id) }
            kind = .emit(name, args: args)
        case .keyword(.become):
            advance()
            kind = .become(parseExpression())
        case .keyword(.abort):
            advance()
            kind = .abort(atStatementEnd ? nil : parseExpression())
        case .keyword(.assert):
            advance()
            kind = .assert(parseExpression())
        case .keyword(.while):
            advance()
            let condition = parseCondition()
            kind = .while(condition, parseBlock("'{' and the body of the loop"))
        case .keyword(.for):
            advance()
            let pattern = parsePattern()
            expect(.keyword(.in), "'in' and the sequence")
            let sequence = parseExpression()
            kind = .for(pattern, in: sequence, parseBlock("'{' and the body of the loop"))
        case .keyword(.fn) where peek().kind == .lowerId:
            guard let decl = parseFnDecl() else { return failed(start, id) }
            kind = .fn(decl)
        default:
            let expr = parseInitializer()
            if Self.isAssignment(current) {
                error("only a variable is assigned, as in 'x = …'; fields of other values never change",
                      at: current.range)
                synchronize()
            }
            kind = .expr(expr)
        }
        return Stmt(id: id, range: range(from: start), kind: kind)
    }

    private mutating func failed(_ start: Int, _ id: NodeID) -> Stmt {
        Stmt(id: id, range: range(from: start), kind: .expr(Expr(id: makeID(), range: range(from: start), kind: .error)))
    }

    /// Whether the statement ends here, so that `return` and `abort` have
    /// no operand.
    private var atStatementEnd: Bool {
        at(.semicolon) || at(.rightBrace) || atEnd
    }

    static func isAssignment(_ token: Token) -> Bool {
        guard case .op(let op) = token.kind else { return false }
        return Self.assignmentOperators.contains(op)
    }

    static let assignmentOperators: Set<Operator> = [
        .assign, .plusAssign, .minusAssign, .starAssign, .slashAssign, .percentAssign,
        .ampersandAssign, .barAssign, .caretAssign, .shiftLeftAssign, .shiftRightAssign,
        .shiftRightUnsignedAssign,
    ]

    /// `Initializer ::= Expression | Await` with
    /// `Await ::= 'await' Expression ( 'else' ( LowerId | '_' ) Block )?`.
    /// An `else` before `{` or `if` belongs to an `if` (grammar §5 rule 10).
    mutating func parseInitializer() -> Expr {
        guard at(.await) else { return parseExpression() }
        return parseAwait()
    }

    mutating func parseAwait() -> Expr {
        let start = start
        let id = makeID()
        advance()  // 'await'
        let operand = parseExpression()
        var failure: AwaitElse? = nil
        if at(.else) && (peek().kind == .lowerId || peek().kind == .punct(.underscore)) {
            advance()  // 'else'
            let binding = advance()
            let block = parseBlock("'{' and the block that handles the failure")
            failure = AwaitElse(binding: binding.kind == .lowerId ? ident(binding) : nil, block: block)
        }
        return Expr(id: id, range: range(from: start), kind: .await(operand, else: failure))
    }

    // MARK: Entry points (§4.6)

    /// `'boot' '(' Pattern ')' Block`
    mutating func parseBoot() -> BootDecl? {
        advance()  // 'boot'
        guard expect(.punct(.leftParen), "'(' and the pattern of the capabilities") != nil else { return nil }
        let pattern = parsePattern()
        guard expect(.rightParen) != nil else { return nil }
        return BootDecl(parameter: pattern, body: parseBlock("'{' and the body of 'boot'"))
    }

    /// `'test' ( LowerId | StringLiteral ) ( '(' Pattern ')' )? Block`
    mutating func parseTest() -> TestDecl? {
        advance()  // 'test'
        let name: TestDecl.Name
        switch current.kind {
        case .lowerId:
            name = .ident(ident(advance()))
        case .string(let scalars):
            let token = advance()
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars)
            name = .string(String(text), SourceRange(token.range))
        default:
            errorExpected("the name of the test, a name or a string")
            return nil
        }
        var parameter: Pattern? = nil
        if eat(.leftParen) != nil {
            parameter = parsePattern()
            guard expect(.rightParen) != nil else { return nil }
        }
        return TestDecl(name: name, parameter: parameter, body: parseBlock("'{' and the body of the test"))
    }
}
