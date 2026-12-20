/// Types (grammar §4.10).
extension Parser {
    /// `Type ::= FunctionType | OptionalType`
    mutating func parseType() -> TypeExpr {
        let start = start
        if at(.fn) {
            return parseFunctionType()
        }
        let primary = parsePrimaryType()
        if eat(.question) != nil {
            return TypeExpr(id: makeID(), range: range(from: start), kind: .optional(primary))
        }
        return primary
    }

    /// `'fn' '(' ( Type ( ',' Type )* )? ')' '->' Type`. An optional
    /// function type needs parentheses: `(fn(A) -> B)?`.
    mutating func parseFunctionType() -> TypeExpr {
        let start = start
        let id = makeID()
        advance()  // 'fn'
        var params: [TypeExpr] = []
        guard expect(.leftParen) != nil else {
            return TypeExpr(id: id, range: range(from: start), kind: .error)
        }
        if !at(.rightParen) {
            repeat {
                params.append(parseType())
            } while eat(.comma) != nil
        }
        guard expect(.rightParen) != nil,
              expect(.punct(.arrow), "'->' and the result type of the function type") != nil else {
            return TypeExpr(id: id, range: range(from: start), kind: .error)
        }
        let result = parseType()
        return TypeExpr(id: id, range: range(from: start), kind: .function(params: params, result: result))
    }

    /// `NamedType | '(' Type ( ',' Type )* ')' | '[' Type ( ':' Type )? ']'`.
    /// `(T)` is `T` itself.
    mutating func parsePrimaryType() -> TypeExpr {
        let start = start
        switch current.kind {
        case .punct(.leftParen):
            let id = makeID()
            advance()
            var elements: [TypeExpr] = [parseType()]
            while eat(.comma) != nil {
                elements.append(parseType())
            }
            guard expect(.rightParen) != nil else {
                return TypeExpr(id: id, range: range(from: start), kind: .error)
            }
            if elements.count == 1 { return elements[0] }
            return TypeExpr(id: id, range: range(from: start), kind: .tuple(elements))
        case .punct(.leftBracket):
            let id = makeID()
            advance()
            let element = parseType()
            var kind: TypeExpr.Kind = .list(element)
            if eat(.colon) != nil {
                kind = .dict(key: element, value: parseType())
            }
            guard expect(.rightBracket) != nil else {
                return TypeExpr(id: id, range: range(from: start), kind: .error)
            }
            return TypeExpr(id: id, range: range(from: start), kind: kind)
        default:
            guard let named = parseNamedType() else {
                return TypeExpr(id: makeID(), range: range(from: start), kind: .error)
            }
            return TypeExpr(id: makeID(), range: named.range, kind: .named(named))
        }
    }

    /// `( LowerId '.' )* UpperId TypeArgs?`
    mutating func parseNamedType() -> NamedType? {
        let start = start
        let id = makeID()
        var modulePath: [Ident] = []
        while at(.lowerId) && peek().kind == .punct(.dot) {
            modulePath.append(ident(advance()))
            advance()  // '.'
        }
        guard let name = parseUpperId(modulePath.isEmpty ? "a type" : "a type name after '.'") else {
            return nil
        }
        var args: [TypeExpr] = []
        if eat(.less) != nil {
            repeat {
                args.append(parseType())
            } while eat(.comma) != nil
            expectClosingAngle()
        }
        return NamedType(id: id, range: range(from: start), modulePath: modulePath, name: name, args: args)
    }

    /// `( '<' TypeParam ( ',' TypeParam )* '>' )?`
    mutating func parseTypeParamsIfPresent() -> [TypeParam] {
        guard eat(.less) != nil else { return [] }
        var params: [TypeParam] = []
        repeat {
            let start = start
            let id = makeID()
            guard let name = parseIdentifier("a type parameter") else { break }
            var bounds: [NamedType] = []
            if eat(.colon) != nil {
                repeat {
                    guard let bound = parseNamedType() else { break }
                    bounds.append(bound)
                } while eat(.ampersand) != nil
            }
            params.append(TypeParam(id: id, range: range(from: start), name: name, bounds: bounds))
        } while eat(.comma) != nil
        expectClosingAngle()
        return params
    }

    /// The `>` that closes type arguments or type parameters. A `>>` or
    /// `>>>` token is split: its first `>` closes this list and the rest
    /// stays for the enclosing ones (grammar §3.6).
    mutating func expectClosingAngle() {
        let token = current
        switch token.kind {
        case .op(.greater):
            advance()
        case .op(.shiftRight), .op(.shiftRightUnsigned):
            let rest: Operator = token.kind == .op(.shiftRight) ? .greater : .shiftRight
            let split = token.range.lowerBound + 1
            lastEnd = split
            tokens[index] = Token(.op(rest), split..<token.range.upperBound, followsLineBreak: false)
        default:
            errorExpected("'>'")
        }
    }
}
