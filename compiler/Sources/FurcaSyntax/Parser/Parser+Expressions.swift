/// Expressions (grammar §4.8). Task group 9 parses literals, names and
/// prefix operators; groups 11 and 12 add the rest.
extension Parser {
    mutating func parseExpression() -> Expr {
        parseUnary()
    }

    /// `( '-' | '!' | '~' | 'create' ) UnaryExpr | PrimaryExpr`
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
        } else {
            errorExpected("an expression")
            kind = .error
        }
        return Expr(id: id, range: range(from: start), kind: kind)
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
