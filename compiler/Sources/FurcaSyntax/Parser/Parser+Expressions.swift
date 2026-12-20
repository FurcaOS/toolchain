/// The levels of the binary operators of grammar §4.8, from the loosest to
/// the tightest. Prefix operators and postfix suffixes bind tighter than
/// all of them; comparisons do not associate, every other level associates
/// to the left.
enum BinaryLevel: Int, Comparable {
    case or = 1, and, compare, pipe, bitOr, bitXor, bitAnd, shift, additive, multiplicative

    init?(_ op: Operator) {
        switch op {
        case .or: self = .or
        case .and: self = .and
        case .equal, .notEqual, .less, .lessEqual, .greater, .greaterEqual: self = .compare
        case .pipe: self = .pipe
        case .bar: self = .bitOr
        case .caret: self = .bitXor
        case .ampersand: self = .bitAnd
        case .shiftLeft, .shiftRight, .shiftRightUnsigned: self = .shift
        case .plus, .minus: self = .additive
        case .star, .slash, .percent: self = .multiplicative
        default: return nil
        }
    }

    static func < (lhs: BinaryLevel, rhs: BinaryLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Expressions (grammar §4.8). Behavior values (`actor { … }`) follow with
/// actors in group 15.
extension Parser {
    /// `Expression ::= OrExpr | LambdaExpr`
    mutating func parseExpression() -> Expr {
        guard at(.fn) else { return parseBinary(above: nil) }
        let lambda = parseLambda()
        // A lambda with an `=>` body takes everything to its right; one
        // with a block body ends at its `}` (grammar §5 rule 8).
        if binaryLevel(of: current) != nil || at(.leftParen) || at(.leftBracket) || at(.dot) {
            error(Self.lambdaOperandMessage, at: current.range)
        }
        return lambda
    }

    static let lambdaOperandMessage =
        "a lambda is never an operand or a callee; put it in parentheses, as in '(fn (x) => x)(1)'"

    /// The operators from `||` to `*` by precedence climbing: one loop
    /// takes every operator that binds tighter than `minimum`, and its right
    /// operand takes the operators that bind tighter than itself, so each
    /// level associates to the left. `x is T` sits on the level of the
    /// comparisons.
    mutating func parseBinary(above minimum: BinaryLevel?) -> Expr {
        var left = parseUnary()
        while let level = binaryLevel(of: current), minimum.map({ level > $0 }) ?? true {
            let operatorToken = advance()
            if level == .compare && isComparison(left) {
                error("comparisons do not chain; write 'a < b && b < c'", at: operatorToken.range)
            }
            let kind: Expr.Kind
            switch operatorToken.kind {
            case .op(let op):
                let right = parseBinary(above: level)
                if op == .pipe { checkPipeTarget(right) }
                kind = .binary(op, left, right)
            default: kind = .is(left, parseType())  // `is`, the only keyword level
            }
            left = Expr(id: makeID(), range: range(from: left.range.start), kind: kind)
        }
        return left
    }

    private func binaryLevel(of token: Token) -> BinaryLevel? {
        switch token.kind {
        case .op(let op): BinaryLevel(op)
        case .keyword(.is): .compare
        default: nil
        }
    }

    /// `x |> f(a)` means `f(x, a)`, so the right operand of `|>` names a
    /// function or calls one.
    private mutating func checkPipeTarget(_ target: Expr) {
        switch target.kind {
        case .literal, .unary, .binary, .is, .tuple, .list, .dict:
            error("the right operand of '|>' is a function or a call, as in 'x |> f(a)'",
                  at: target.range.range)
        default:
            break
        }
    }

    /// Whether `expr` is a comparison without parentheses (grammar §5
    /// rule 9).
    private func isComparison(_ expr: Expr) -> Bool {
        switch expr.kind {
        case .is: true
        case .binary(let op, _, _): BinaryLevel(op) == .compare
        default: false
        }
    }

    /// `( '-' | '!' | '~' | 'create' ) UnaryExpr | PostfixExpr`
    mutating func parseUnary() -> Expr {
        let start = start
        let op: UnaryOperator? = switch current.kind {
        case .op(.minus): .negate
        case .op(.bang): .not
        case .op(.tilde): .complement
        case .keyword(.create): .create
        default: nil
        }
        guard let op else { return parsePostfix() }
        let id = makeID()
        advance()
        let operand = parseUnary()
        return Expr(id: id, range: range(from: start), kind: .unary(op, operand))
    }

    /// `PrimaryExpr ( CallSuffix | MemberSuffix | IndexSuffix )*`. A suffix
    /// never starts a line, because a `;` is inserted before `(` and `[`
    /// (§3.3); `.` continues the line before it.
    mutating func parsePostfix() -> Expr {
        var expr = parsePrimary()
        while true {
            let kind: Expr.Kind
            if eat(.leftParen) != nil {
                let args = parseArguments()
                guard expect(.punct(.rightParen), "',' or ')'") != nil else { return failed(from: expr) }
                kind = .call(expr, args: args)
            } else if eat(.dot) != nil {
                guard let name = parseIdentifier("a member name after '.'") else { return failed(from: expr) }
                kind = .member(expr, name)
            } else if eat(.leftBracket) != nil {
                let key = parseExpression()
                guard expect(.rightBracket) != nil else { return failed(from: expr) }
                kind = .index(expr, key)
            } else {
                return expr
            }
            expr = Expr(id: makeID(), range: range(from: expr.range.start), kind: kind)
        }
    }

    /// `( Argument ( ',' Argument )* ','? )?` up to the `)`, with
    /// `Argument ::= ( LowerId ':' )? Expression`.
    mutating func parseArguments() -> [Argument] {
        var args: [Argument] = []
        while !at(.rightParen) && !atEnd {
            let start = start
            var label: Ident? = nil
            if at(.lowerId) && peek().kind == .punct(.colon) {
                label = ident(advance())
                advance()  // ':'
            }
            let value = parseExpression()
            args.append(Argument(range: range(from: start), label: label, value: value))
            if eat(.comma) == nil { break }
        }
        return args
    }

    /// An error node from the start of `expr` to the last token taken.
    private mutating func failed(from expr: Expr) -> Expr {
        Expr(id: makeID(), range: range(from: expr.range.start), kind: .error)
    }

    /// `LiteralExpr | Identifier | 'self' | ParenExpr | CollectionExpr
    /// | Block | IfExpr | MatchExpr`; a lambda here is an error (grammar §5
    /// rule 8), and behaviors follow in group 15.
    mutating func parsePrimary() -> Expr {
        let start = start
        let id = makeID()
        let kind: Expr.Kind
        if let literal = literal(of: current) {
            advance()
            kind = .literal(literal)
        } else if atIdentifier {
            kind = .name(ident(advance()))
        } else if eat(.self) != nil {
            kind = .self
        } else if at(.leftParen) {
            kind = parseParenthesized()
        } else if at(.leftBracket) {
            kind = parseCollection()
        } else if at(.leftBrace) {
            kind = .block(parseBlock())
        } else if at(.if) {
            return parseIf()
        } else if at(.match) {
            return parseMatch()
        } else if at(.fn) {
            error(Self.lambdaOperandMessage, at: current.range)
            return parseLambda()
        } else if at(.actor) {
            error("behavior expressions are not supported by the parser yet", at: current.range)
            synchronize()
            kind = .error
        } else {
            errorExpected("an expression")
            kind = .error
        }
        return Expr(id: id, range: range(from: start), kind: kind)
    }

    /// `'(' Expression ( ( ',' Expression )+ ','? )? ')'`: `(e)` groups and
    /// `(e, …)` is a tuple (grammar §5 rule 5). There is no empty and no
    /// one-element tuple.
    private mutating func parseParenthesized() -> Expr.Kind {
        advance()  // '('
        if at(.rightParen) {
            error("there is no empty tuple; '()' is not a value", at: current.range)
            advance()
            return .error
        }
        var elements = [parseExpression()]
        while eat(.comma) != nil {
            if at(.rightParen) {
                if elements.count == 1 {
                    error("there is no one-element tuple; remove the ','", at: current.range)
                }
                break  // a trailing comma
            }
            elements.append(parseExpression())
        }
        guard expect(.punct(.rightParen), "',' or ')'") != nil else { return .error }
        return elements.count == 1 ? .paren(elements[0]) : .tuple(elements)
    }

    /// `'[' ( ':' | CollectionBody )? ']'`: the token after the first
    /// element decides between a dict and a list (grammar §5 rule 5).
    private mutating func parseCollection() -> Expr.Kind {
        advance()  // '['
        if eat(.rightBracket) != nil { return .list([], rest: nil) }
        if at(.colon) && peek().kind == .punct(.rightBracket) {
            advance()
            advance()
            return .dict([])
        }
        if at(.ellipsis) {
            error("a list needs an element before '...'; '[...xs]' is written 'xs'", at: current.range)
            return .error
        }
        let first = parseExpression()
        return at(.colon) ? parseDict(first: first) : parseList(first: first)
    }

    /// `Expression ( ',' Expression )* ( ',' '...' Expression )? ','? ']'`
    private mutating func parseList(first: Expr) -> Expr.Kind {
        var elements = [first]
        var rest: Expr? = nil
        while eat(.comma) != nil {
            if at(.rightBracket) { break }  // a trailing comma
            if eat(.ellipsis) != nil {
                rest = parseExpression()
                eat(.comma)
                break
            }
            elements.append(parseExpression())
        }
        guard expect(.punct(.rightBracket), "',' or ']'") != nil else { return .error }
        return .list(elements, rest: rest)
    }

    /// `':' Expression ( ',' Expression ':' Expression )* ','? ']'` after
    /// the first key.
    private mutating func parseDict(first: Expr) -> Expr.Kind {
        var entries: [DictEntry] = []
        var key = first
        while true {
            guard expect(.punct(.colon), "':' and the value of the entry") != nil else { return .error }
            entries.append(DictEntry(key: key, value: parseExpression()))
            guard eat(.comma) != nil, !at(.rightBracket) else { break }
            key = parseExpression()
        }
        guard expect(.punct(.rightBracket), "',' or ']'") != nil else { return .error }
        return .dict(entries)
    }

    /// `'if' Condition Block ( 'else' ( IfExpr | Block ) )?`. An `else`
    /// before anything else is the failure branch of an `await` (grammar §5
    /// rule 10) and stays for it.
    mutating func parseIf() -> Expr {
        let start = start
        let id = makeID()
        advance()  // 'if'
        let condition = parseCondition()
        let then = parseBlock("'{' and the block of the 'if'")
        var elseBranch: Expr? = nil
        if at(.else) && (peek().kind == .punct(.leftBrace) || peek().kind == .keyword(.if)) {
            advance()  // 'else'
            if at(.if) {
                elseBranch = parseIf()
            } else {
                let blockStart = self.start
                let blockID = makeID()
                let block = parseBlock()
                elseBranch = Expr(id: blockID, range: range(from: blockStart), kind: .block(block))
            }
        }
        return Expr(id: id, range: range(from: start), kind: .if(condition, then: then, else: elseBranch))
    }

    /// `Expression | 'let' Pattern '=' Expression`; the expression ends
    /// before the `{` of the block (grammar §5 rule 3).
    mutating func parseCondition() -> Condition {
        guard eat(.let) != nil else { return .expr(parseExpression()) }
        let pattern = parsePattern()
        expect(.op(.assign), "'=' and the value to match")
        return .let(pattern, parseExpression())
    }

    /// `'match' Expression '{' ( MatchArm ( ArmSep+ MatchArm )* ArmSep* )? '}'`
    /// with `ArmSep ::= ',' | ';'`.
    mutating func parseMatch() -> Expr {
        let start = start
        let id = makeID()
        advance()  // 'match'
        let subject = parseExpression()
        guard expect(.punct(.leftBrace), "'{' and the arms of the match") != nil else {
            return Expr(id: id, range: range(from: start), kind: .error)
        }
        var arms: [MatchArm] = []
        skipArmSeparators()
        while !at(.rightBrace) && !atEnd {
            let before = index
            arms.append(parseMatchArm())
            if at(.comma) || at(.semicolon) {
                skipArmSeparators()
            } else if !at(.rightBrace) {
                errorExpected("',' or a line break between match arms")
                synchronize(openBrackets: 0)
                skipArmSeparators()
            }
            if index == before { advance() }
        }
        expect(.rightBrace)
        return Expr(id: id, range: range(from: start), kind: .match(subject, arms: arms))
    }

    private mutating func skipArmSeparators() {
        while eat(.comma) != nil || eat(.semicolon) != nil {}
    }

    /// `Pattern Guard? '=>' Expression`
    private mutating func parseMatchArm() -> MatchArm {
        let start = start
        let id = makeID()
        let pattern = parsePattern()
        let guardExpr = parseGuardIfPresent()
        let body: Expr
        if expect(.punct(.fatArrow), "'=>' and the value of the arm") != nil {
            body = parseExpression()
        } else {
            body = Expr(id: makeID(), range: range(from: self.start), kind: .error)
        }
        return MatchArm(id: id, range: range(from: start), pattern: pattern, guardExpr: guardExpr, body: body)
    }

    /// `Guard ::= 'if' Expression`, after a match pattern or a handler head.
    mutating func parseGuardIfPresent() -> Expr? {
        guard eat(.if) != nil else { return nil }
        return parseExpression()
    }

    /// `'fn' '(' ParamList? ')' ReturnType? ( '=>' Expression | Block )`
    mutating func parseLambda() -> Expr {
        let start = start
        let id = makeID()
        advance()  // 'fn'
        guard expect(.punct(.leftParen), "'(' and the parameters of the lambda") != nil else {
            return Expr(id: id, range: range(from: start), kind: .error)
        }
        let params = parseParamList()
        guard expect(.punct(.rightParen), "',' or ')'") != nil else {
            return Expr(id: id, range: range(from: start), kind: .error)
        }
        let returnType = eat(.arrow) != nil ? parseType() : nil
        let body: FnBody
        if eat(.fatArrow) != nil {
            body = .expr(parseExpression())
        } else if at(.leftBrace) {
            body = .block(parseBlock())
        } else {
            errorExpected("'=>' or '{' and the body of the lambda")
            return Expr(id: id, range: range(from: start), kind: .error)
        }
        return Expr(id: id, range: range(from: start),
                    kind: .lambda(params: params, returnType: returnType, body: body))
    }

    /// The literal of a literal token or of `true`, `false`, `nil`, `undef`.
    func literal(of token: Token) -> Literal? {
        switch token.kind {
        case .integer(let value): .integer(value, negative: false)
        case .character(let scalar): .character(scalar)
        case .string(let scalars): .string(scalars)
        case .symbol: .symbol(file.text((token.range.lowerBound + 1)..<token.range.upperBound))
        case .keyword(.true): .bool(true)
        case .keyword(.false): .bool(false)
        case .keyword(.nil): .nil
        case .keyword(.undef): .undef
        default: nil
        }
    }
}
