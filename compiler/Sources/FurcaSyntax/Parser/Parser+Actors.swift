/// Actors, mixins, handlers and behavior expressions (grammar §4.5).
extension Parser {
    /// `'actor' UpperId TypeParams? StateParams? Conformance? MixinUse? ActorBody`
    mutating func parseActor() -> ActorDecl? {
        advance()  // 'actor'
        guard let name = parseIdentifier("the name of the actor") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        var stateParams: [Param]? = nil
        if eat(.leftParen) != nil {
            stateParams = parseParamList(stateParameters: true)
            guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
        }
        let conformances = parseConformancesIfPresent()
        var mixins: [NamedType] = []
        if eat(.with) != nil {
            repeat {
                guard let mixin = parseNamedType() else { break }
                mixins.append(mixin)
            } while eat(.comma) != nil
        }
        guard let body = parseActorBody("'{' and the body of the actor") else { return nil }
        return ActorDecl(name: name, typeParams: typeParams, stateParams: stateParams,
                         conformances: conformances, mixins: mixins, body: body)
    }

    /// `'mixin' UpperId TypeParams? Conformance? ActorBody`
    mutating func parseMixin() -> MixinDecl? {
        advance()  // 'mixin'
        guard let name = parseIdentifier("the name of the mixin") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        if at(.leftParen) {
            error("a mixin has no state parameters; declare fields with 'let' or 'var'", at: current.range)
            return nil
        }
        let conformances = parseConformancesIfPresent()
        guard let body = parseActorBody("'{' and the body of the mixin") else { return nil }
        return MixinDecl(name: name, typeParams: typeParams, conformances: conformances, body: body)
    }

    /// `ActorBody ::= '{' ( ActorMember | ';' )* '}'` with
    /// `ActorMember ::= FieldDecl | FnDecl | Handler`.
    mutating func parseActorBody(_ what: String) -> ActorBody? {
        let start = start
        guard let members = parseMemberList(what, member: { parser -> ActorMember? in
            switch parser.current.kind {
            case .keyword(.var), .keyword(.let): return parser.parseField().map(ActorMember.field)
            case .keyword(.fn): return parser.parseFnDecl().map(ActorMember.method)
            case .keyword(.on): return parser.parseHandler().map(ActorMember.handler)
            default:
                parser.errorExpected("'on', 'fn', 'let' or 'var'")
                return nil
            }
        }) else { return nil }
        return ActorBody(range: range(from: start), members: members)
    }

    /// `FieldDecl ::= ( 'var' | 'let' ) LowerId TypeAnnotation? '=' Expression`
    private mutating func parseField() -> FieldDecl? {
        let start = start
        let id = makeID()
        let isVar = advance().kind == .keyword(.var)
        guard let name = parseIdentifier("the name of the field") else { return nil }
        let type = eat(.colon) != nil ? parseType() : nil
        guard expect(.op(.assign), "'=' and the initial value of the field") != nil else { return nil }
        let value = parseExpression()
        return FieldDecl(id: id, range: range(from: start), isVar: isVar, name: name, type: type, value: value)
    }

    /// `'on'` followed by a selector head `name(…)`, an event head
    /// `source.name(…)` or a pattern (grammar §5 rule 4), then a guard and
    /// a block.
    private mutating func parseHandler() -> Handler? {
        let start = start
        let id = makeID()
        advance()  // 'on'
        let head: Handler.Head
        if at(.lowerId) && peek().kind == .punct(.leftParen) {
            guard let selector = parseHandlerSignature() else { return nil }
            head = selector
        } else if at(.lowerId) && peek().kind == .punct(.dot) && peek(2).kind == .lowerId
                    && peek(3).kind == .punct(.leftParen) {
            let source = ident(advance())
            advance()  // '.'
            let name = ident(advance())
            advance()  // '('
            let params = parseParamList()
            guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
            head = .event(source: source, name: name, params: params)
        } else if at(.lowerId) && peek().kind == .punct(.dot) && peek(2).kind == .lowerId {
            let name = "\(self.name(of: current)).\(self.name(of: peek(2)))"
            error("an event handler lists the parameters of the event, as in 'on \(name)(…)'",
                  at: current.range.lowerBound..<peek(2).range.upperBound)
            return nil
        } else {
            head = .pattern(parsePattern())
        }
        let guardExpr = parseGuardIfPresent()
        let body = bodiesOptional && !at(.leftBrace) ? nil : parseBlock("'{' and the body of the handler")
        return Handler(id: id, range: range(from: start), head: head, guardExpr: guardExpr, body: body)
    }

    /// `BehaviorExpr ::= 'actor' ActorBody`
    mutating func parseBehavior() -> Expr {
        let start = start
        let id = makeID()
        advance()  // 'actor'
        guard let body = parseActorBody("'{' and the body of the behavior") else {
            return Expr(id: id, range: range(from: start), kind: .error)
        }
        return Expr(id: id, range: range(from: start), kind: .behavior(body))
    }
}
