/// Parameters (grammar §4.2), shared by lambdas, functions, records, enum
/// cases, protocol members and handlers. Group 13 adds the declarations.
extension Parser {
    /// `ParamList ::= Param ( ',' Param )* ','?` up to the closing `)`,
    /// which the caller takes.
    /// `stateParameters` allows `var` and `let` before each parameter, as
    /// in the state parameters of an actor (§4.5).
    mutating func parseParamList(stateParameters: Bool = false) -> [Param] {
        var params: [Param] = []
        while !at(.rightParen) && !atEnd {
            guard let param = parseParam(stateParameter: stateParameters) else { break }
            params.append(param)
            if eat(.comma) == nil { break }
        }
        return params
    }

    /// `Param ::= LowerId TypeAnnotation? ( '=' Expression )?`
    mutating func parseParam(stateParameter: Bool = false) -> Param? {
        let start = start
        let id = makeID()
        var binding = Param.Binding.plain
        if at(.var) || at(.let) {
            if !stateParameter {
                error("only the state parameters of an actor are marked 'var' or 'let'", at: current.range)
            }
            binding = advance().kind == .keyword(.var) ? .var : .let
        }
        guard let name = parseIdentifier("a parameter name") else { return nil }
        let type = eat(.colon) != nil ? parseType() : nil
        let defaultValue = eat(.op(.assign)) != nil ? parseExpression() : nil
        return Param(id: id, range: range(from: start), binding: binding, name: name, type: type,
                     defaultValue: defaultValue)
    }
}

/// Functions (grammar §4.2), records and enums (§4.3).
extension Parser {
    /// `FnSignature FnBody` with `FnSignature ::= 'fn' LowerId TypeParams?
    /// '(' ParamList? ')' ReturnType?` and `FnBody ::= Block | '=' Expression`.
    /// Protocol methods may omit the body (`bodyRequired: false`).
    mutating func parseFnDecl(bodyRequired: Bool = true) -> FnDecl? {
        let start = start
        let id = makeID()
        advance()  // 'fn'
        guard let name = parseIdentifier("the name of the function") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        guard expect(.punct(.leftParen), "'(' and the parameters of the function") != nil else { return nil }
        let params = parseParamList()
        guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
        let returnType = eat(.arrow) != nil ? parseType() : nil
        let body: FnBody?
        if eat(.op(.assign)) != nil {
            body = .expr(parseExpression())
        } else if at(.leftBrace) {
            body = .block(parseBlock())
        } else if bodyRequired && !bodiesOptional {
            errorExpected("'{' or '=' and the body of the function")
            return nil
        } else {
            body = nil
        }
        return FnDecl(id: id, range: range(from: start), name: name, typeParams: typeParams,
                      params: params, returnType: returnType, body: body)
    }

    /// `FieldList ::= '(' ParamList? ')'`, if present.
    mutating func parseFieldListIfPresent() -> [Param]?? {
        guard eat(.leftParen) != nil else { return .some(nil) }
        let fields = parseParamList()
        guard expect(.punct(.rightParen), "',' or ')'") != nil else { return nil }
        return .some(fields)
    }

    /// `Conformance ::= ':' NamedType ( ',' NamedType )*`, if present.
    mutating func parseConformancesIfPresent() -> [NamedType] {
        guard eat(.colon) != nil else { return [] }
        var types: [NamedType] = []
        repeat {
            guard let type = parseNamedType() else { break }
            types.append(type)
        } while eat(.comma) != nil
        return types
    }

    /// `'{' ( Member | ';' )* '}'`: each member is parsed by `member`, which
    /// returns `nil` after an error; the parse then skips to the next
    /// member. Returns `nil` when the `{` is missing.
    mutating func parseMemberList<Member>(
        _ what: String, member: (inout Parser) -> Member?
    ) -> [Member]? {
        guard expect(.punct(.leftBrace), what) != nil else { return nil }
        var members: [Member] = []
        skipSemicolons()
        while !at(.rightBrace) && !atEnd {
            let before = index
            if let parsed = member(&self) {
                members.append(parsed)
            } else {
                synchronize()
            }
            skipSemicolons()
            if index == before { advance() }
        }
        expect(.rightBrace)
        return members
    }

    /// `'record' UpperId TypeParams? FieldList? Conformance? RecordBody?`
    /// with `RecordBody ::= '{' ( FnDecl | ';' )* '}'`.
    mutating func parseRecord() -> RecordDecl? {
        advance()  // 'record'
        guard let name = parseIdentifier("the name of the record") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        guard let fields = parseFieldListIfPresent() else { return nil }
        let conformances = parseConformancesIfPresent()
        var methods: [FnDecl] = []
        if at(.leftBrace) {
            methods = parseMemberList("'{'") { parser in
                guard parser.at(.fn) else {
                    parser.errorExpected("a method; a record body holds only functions")
                    return nil
                }
                return parser.parseFnDecl()
            } ?? []
        }
        return RecordDecl(name: name, typeParams: typeParams, fields: fields,
                          conformances: conformances, methods: methods)
    }

    /// `'enum' UpperId TypeParams? Conformance? '{' ( EnumMember | ';' )* '}'`
    /// with `EnumMember ::= 'case' EnumCase ( ',' EnumCase )* | FnDecl`.
    mutating func parseEnum() -> EnumDecl? {
        advance()  // 'enum'
        guard let name = parseIdentifier("the name of the enum") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        let conformances = parseConformancesIfPresent()
        enum Member { case cases([EnumCase]), method(FnDecl) }
        guard let members = parseMemberList("'{' and the cases of the enum", member: { parser -> Member? in
            if parser.at(.fn) { return parser.parseFnDecl().map(Member.method) }
            guard parser.eat(.case) != nil else {
                if parser.at(.upperId) {
                    parser.error("a case starts with 'case', as in 'case \(parser.name(of: parser.current))'",
                                 at: parser.current.range)
                }
                parser.errorExpected("'case' or a method")
                return nil
            }
            var cases: [EnumCase] = []
            repeat {
                let start = parser.start
                let id = parser.makeID()
                guard let caseName = parser.parseIdentifier("the name of a case") else { return nil }
                guard let fields = parser.parseFieldListIfPresent() else { return nil }
                cases.append(EnumCase(id: id, range: parser.range(from: start), name: caseName, fields: fields))
            } while parser.eat(.comma) != nil
            return .cases(cases)
        }) else { return nil }
        var cases: [EnumCase] = []
        var methods: [FnDecl] = []
        for member in members {
            switch member {
            case .cases(let more): cases += more
            case .method(let method): methods.append(method)
            }
        }
        return EnumDecl(name: name, typeParams: typeParams, conformances: conformances,
                        cases: cases, methods: methods)
    }
}
