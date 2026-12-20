/// Parameters (grammar §4.2), shared by lambdas, functions, records, enum
/// cases, protocol members and handlers. Group 13 adds the declarations.
extension Parser {
    /// `ParamList ::= Param ( ',' Param )* ','?` up to the closing `)`,
    /// which the caller takes.
    mutating func parseParamList() -> [Param] {
        var params: [Param] = []
        while !at(.rightParen) && !atEnd {
            guard let param = parseParam() else { break }
            params.append(param)
            if eat(.comma) == nil { break }
        }
        return params
    }

    /// `Param ::= LowerId TypeAnnotation? ( '=' Expression )?`
    mutating func parseParam() -> Param? {
        let start = start
        let id = makeID()
        guard let name = parseLowerId("a parameter name") else { return nil }
        let type = eat(.colon) != nil ? parseType() : nil
        let defaultValue = eat(.op(.assign)) != nil ? parseExpression() : nil
        return Param(id: id, range: range(from: start), name: name, type: type, defaultValue: defaultValue)
    }
}
