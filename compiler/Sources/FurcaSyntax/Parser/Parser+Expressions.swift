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

/// Expressions (grammar §4.8). Group 11 parses operators, literals, names,
/// grouping, tuples and collections; group 12 adds postfix suffixes,
/// lambdas, `if` and `match`.
extension Parser {
    /// `Expression ::= OrExpr | LambdaExpr`
    mutating func parseExpression() -> Expr {
        parseBinary(above: nil)
    }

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
            case .op(let op): kind = .binary(op, left, parseBinary(above: level))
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
        guard let op else { return parsePrimary() }
        let id = makeID()
        advance()
        let operand = parseUnary()
        return Expr(id: id, range: range(from: start), kind: .unary(op, operand))
    }

    /// `LiteralExpr | Identifier | 'self' | ParenExpr | CollectionExpr`;
    /// blocks, `if`, `match` and behaviors follow in later groups.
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
