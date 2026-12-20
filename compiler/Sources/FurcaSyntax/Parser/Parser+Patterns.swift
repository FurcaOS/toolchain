/// Patterns (grammar §4.9). A `LowerId` binds a value and an `UpperId`
/// refers to something that exists (§5 rule 6).
extension Parser {
    /// `Pattern ::= AsPattern ( '|' AsPattern )*`
    mutating func parsePattern() -> Pattern {
        let start = start
        let first = parseAsPattern()
        guard at(.bar) else { return first }
        let id = makeID()
        var alternatives = [first]
        while eat(.bar) != nil {
            alternatives.append(parseAsPattern())
        }
        return Pattern(id: id, range: range(from: start), kind: .or(alternatives))
    }

    /// `AsPattern ::= TypedPattern ( 'as' LowerId )?`
    mutating func parseAsPattern() -> Pattern {
        let start = start
        let typed = parseTypedPattern()
        guard eat(.as) != nil else { return typed }
        guard let name = parseLowerId("a name after 'as'") else {
            return Pattern(id: makeID(), range: range(from: start), kind: .error)
        }
        return Pattern(id: makeID(), range: range(from: start), kind: .as(typed, name))
    }

    /// `TypedPattern ::= PrimaryPattern ( 'is' Type )?`
    mutating func parseTypedPattern() -> Pattern {
        let start = start
        let primary = parsePrimaryPattern()
        guard eat(.is) != nil else { return primary }
        let type = parseType()
        return Pattern(id: makeID(), range: range(from: start), kind: .typed(primary, type))
    }

    mutating func parsePrimaryPattern() -> Pattern {
        let start = start
        let id = makeID()
        func node(_ kind: Pattern.Kind) -> Pattern {
            Pattern(id: id, range: range(from: start), kind: kind)
        }

        if let literal = literal(of: current) {
            advance()
            return node(.literal(literal))
        }
        switch current.kind {
        case .punct(.underscore):
            advance()
            return node(.wildcard)
        case .op(.minus):
            // `-1`: the sign belongs to the literal.
            advance()
            guard case .integer(let magnitude) = current.kind else {
                errorExpected("an integer after '-' in a pattern")
                return node(.error)
            }
            advance()
            return node(.literal(.integer(magnitude, negative: true)))
        case .punct(.dollar):
            return parseTagPattern(start: start, id: id)
        case .lowerId where peek().kind == .punct(.dot), .upperId:
            return parseConstructorPattern(start: start, id: id)
        case .lowerId, .quotedId:
            return node(.binding(ident(advance())))
        case .punct(.leftParen):
            advance()
            var elements = [parsePattern()]
            while eat(.comma) != nil {
                if at(.rightParen) && elements.count > 1 { break }  // trailing comma
                elements.append(parsePattern())
            }
            guard expect(.rightParen) != nil else { return node(.error) }
            return elements.count == 1 ? elements[0] : node(.tuple(elements))
        case .punct(.leftBracket):
            return parseListPattern(start: start, id: id)
        default:
            errorExpected("a pattern")
            return node(.error)
        }
    }

    /// `'$' ( Identifier ( '.' Identifier )* | '(' Expression ')' )`
    private mutating func parseTagPattern(start: Int, id: NodeID) -> Pattern {
        advance()  // '$'
        if eat(.leftParen) != nil {
            let expr = parseExpression()
            guard expect(.rightParen) != nil else {
                return Pattern(id: id, range: range(from: start), kind: .error)
            }
            return Pattern(id: id, range: range(from: start), kind: .tagExpr(expr))
        }
        var path: [Ident] = []
        repeat {
            guard let segment = parseIdentifier(path.isEmpty ? "a name or '(' after '$'" : "a name after '.'") else {
                return Pattern(id: id, range: range(from: start), kind: .error)
            }
            path.append(segment)
        } while eat(.dot) != nil
        return Pattern(id: id, range: range(from: start), kind: .tagPath(path))
    }

    /// `ConstructorRef ( '(' ( PatternArg ( ',' PatternArg )* ','? )? ')' )?`
    /// with `ConstructorRef ::= ( LowerId '.' )* UpperId ( '.' UpperId )*`.
    private mutating func parseConstructorPattern(start: Int, id: NodeID) -> Pattern {
        var path: [Ident] = []
        while at(.lowerId) && peek().kind == .punct(.dot) {
            path.append(ident(advance()))
            advance()  // '.'
        }
        guard let name = parseUpperId(path.isEmpty ? "a pattern" : "a type or case name after '.'") else {
            return Pattern(id: id, range: range(from: start), kind: .error)
        }
        path.append(name)
        while at(.dot) && peek().kind == .upperId {
            advance()  // '.'
            path.append(ident(advance()))
        }
        guard eat(.leftParen) != nil else {
            return Pattern(id: id, range: range(from: start), kind: .constructor(path: path, args: nil))
        }
        var args: [PatternArg] = []
        while !at(.rightParen) {
            let argStart = self.start
            var label: Ident? = nil
            if at(.lowerId) && peek().kind == .punct(.colon) {
                label = ident(advance())
                advance()  // ':'
            }
            let pattern = parsePattern()
            args.append(PatternArg(range: range(from: argStart), label: label, pattern: pattern))
            if eat(.comma) == nil { break }
        }
        guard expect(.rightParen) != nil else {
            return Pattern(id: id, range: range(from: start), kind: .error)
        }
        return Pattern(id: id, range: range(from: start), kind: .constructor(path: path, args: args))
    }

    /// `'[' ( Pattern ( ',' Pattern )* ( ',' '...' Pattern )? ','? )? ']'`
    private mutating func parseListPattern(start: Int, id: NodeID) -> Pattern {
        advance()  // '['
        var elements: [Pattern] = []
        var rest: Pattern? = nil
        if !at(.rightBracket) {
            if at(.ellipsis) {
                error("a list pattern needs an element before '...'; '[...xs]' is written 'xs'",
                      at: current.range)
                return Pattern(id: id, range: range(from: start), kind: .error)
            }
            elements.append(parsePattern())
            while eat(.comma) != nil {
                if at(.rightBracket) { break }  // trailing comma
                if eat(.ellipsis) != nil {
                    rest = parsePattern()
                    eat(.comma)
                    break
                }
                elements.append(parsePattern())
            }
        }
        guard expect(.rightBracket) != nil else {
            return Pattern(id: id, range: range(from: start), kind: .error)
        }
        return Pattern(id: id, range: range(from: start), kind: .list(elements, rest: rest))
    }
}
