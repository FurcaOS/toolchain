/// Protocols and projections (grammar §4.4).
extension Parser {
    /// `'protocol' UpperId TypeParams? TagBase? Conformance? '{' ( ProtocolMember | ';' )* '}'`
    /// or the projection `'protocol' UpperId TypeParams? '=' NamedType Projection`.
    mutating func parseProtocol() -> Decl.Kind? {
        advance()  // 'protocol'
        guard let name = parseIdentifier("the name of the protocol") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        if eat(.op(.assign)) != nil {
            return parseProjection(name: name, typeParams: typeParams).map(Decl.Kind.projection)
        }
        let tagBase = parseTagBaseIfPresent()
        let conformances = parseConformancesIfPresent()
        guard let members = parseMemberList("'{' and the members of the protocol", member: { parser in
            parser.parseProtocolMember()
        }) else { return nil }
        return .protocol(ProtocolDecl(name: name, typeParams: typeParams, tagBase: tagBase,
                                      conformances: conformances, members: members))
    }

    /// `TagBase ::= 'at' '-'? IntegerLiteral`
    private mutating func parseTagBaseIfPresent() -> TagBase? {
        guard at(.at) else { return nil }
        let start = start
        advance()  // 'at'
        let negative = eat(.op(.minus)) != nil
        guard case .integer(let magnitude) = current.kind else {
            errorExpected("the first tag of the protocol, an integer")
            return nil
        }
        advance()
        return TagBase(range: range(from: start), negative: negative, magnitude: magnitude)
    }

    /// `NamedType '{' LowerId ( ',' LowerId )* ','? '}'` after the `=`.
    private mutating func parseProjection(name: Ident, typeParams: [TypeParam]) -> ProjectionDecl? {
        guard let base = parseNamedType() else { return nil }
        guard expect(.punct(.leftBrace), "'{' and the members of the projection") != nil else { return nil }
        var members: [Ident] = []
        repeat {
            if at(.rightBrace) && !members.isEmpty { break }  // a trailing comma
            guard let member = parseLowerId("the name of a member") else {
                synchronize(openBrackets: 1)
                return nil
            }
            members.append(member)
        } while eat(.comma) != nil
        guard expect(.punct(.rightBrace), "',' or '}'") != nil else {
            synchronize(openBrackets: 1)
            return nil
        }
        return ProjectionDecl(name: name, typeParams: typeParams, base: base, members: members)
    }

    /// `FnSignature FnBody? | HandlerSignature Block? | EventDecl`
    private mutating func parseProtocolMember() -> ProtocolMember? {
        switch current.kind {
        case .keyword(.fn):
            return parseFnDecl(bodyRequired: false).map(ProtocolMember.method)
        case .keyword(.on):
            let start = start
            let id = makeID()
            advance()  // 'on'
            guard let head = parseHandlerSignature() else { return nil }
            let body = at(.leftBrace) ? parseBlock() : nil
            return .handler(Handler(id: id, range: range(from: start), head: head, guardExpr: nil, body: body))
        case .keyword(.event):
            let start = start
            let id = makeID()
            advance()  // 'event'
            guard let name = parseIdentifier("the name of the event") else { return nil }
            guard expect(.punct(.leftParen), "'(' and the parameters of the event") != nil else { return nil }
            let params = parseParamList()
            guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
            return .event(EventDecl(id: id, range: range(from: start), name: name, params: params))
        default:
            errorExpected("'on', 'fn' or 'event'")
            return nil
        }
    }

    /// `LowerId '(' ParamList? ')' ReturnType?` after `on`.
    mutating func parseHandlerSignature() -> Handler.Head? {
        guard let name = parseIdentifier("the name of the handler") else { return nil }
        guard expect(.punct(.leftParen), "'(' and the parameters of the handler") != nil else { return nil }
        let params = parseParamList()
        guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
        let returnType = eat(.arrow) != nil ? parseType() : nil
        return .selector(name: name, params: params, returnType: returnType)
    }
}
