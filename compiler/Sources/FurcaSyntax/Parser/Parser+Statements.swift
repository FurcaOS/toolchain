/// Blocks and statements (grammar §4.7). Group 12 reads every statement
/// as an expression statement; group 16 adds the other statements.
extension Parser {
    /// `'{' ';'* ( Statement ( ';'+ Statement )* ';'* )? '}'`. No `;` is
    /// inserted before `}` (§3.3), so the last statement may end there.
    mutating func parseBlock(_ what: String = "'{'") -> Block {
        let start = start
        let id = makeID()
        guard expect(.punct(.leftBrace), what) != nil else {
            return Block(id: id, range: range(from: start), statements: [])
        }
        var statements: [Stmt] = []
        skipSemicolons()
        while !at(.rightBrace) && !atEnd {
            let before = index
            statements.append(parseStatement())
            if at(.semicolon) {
                skipSemicolons()
            } else if !at(.rightBrace) {
                errorExpected("a line break or ';' after the statement")
                synchronize()
                skipSemicolons()
            }
            if index == before { advance() }
        }
        expect(.rightBrace)
        return Block(id: id, range: range(from: start), statements: statements)
    }

    mutating func parseStatement() -> Stmt {
        let start = start
        let id = makeID()
        let expr = parseExpression()
        return Stmt(id: id, range: range(from: start), kind: .expr(expr))
    }
}
