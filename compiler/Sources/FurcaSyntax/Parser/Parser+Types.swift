/// Types (grammar §4.10). Task group 9 parses named types with type
/// arguments and type parameters; group 10 adds the other forms.
extension Parser {
    /// `Type`
    mutating func parseType() -> TypeExpr {
        let start = start
        guard let named = parseNamedType() else {
            return TypeExpr(id: makeID(), range: range(from: start), kind: .error)
        }
        return TypeExpr(id: makeID(), range: named.range, kind: .named(named))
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
            guard let name = parseUpperId("a type parameter") else { break }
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
