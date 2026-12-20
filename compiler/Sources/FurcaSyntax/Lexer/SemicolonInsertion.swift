/// Inserts `;` tokens at line breaks and at the end of the input
/// (grammar §3.3): after an ending token, unless the first token after the
/// line break is a continuing token. Blank lines and lines with only
/// comments produce no tokens, so the next token is already the first one
/// after them.
///
/// An inserted `;` has an empty range at the end of the token before it;
/// a `;` in the source has a range of one code point.
public enum SemicolonInsertion {
    public static func apply(_ tokens: [Token]) -> [Token] {
        var result: [Token] = []
        result.reserveCapacity(tokens.count + tokens.count / 4)
        for token in tokens {
            if let last = result.last, isEnding(last.kind) {
                let atBreak = token.followsLineBreak && !isContinuing(token.kind)
                if atBreak || token.kind == .endOfFile {
                    let end = last.range.upperBound
                    result.append(Token(.punct(.semicolon), end..<end, followsLineBreak: false))
                }
            }
            result.append(token)
        }
        return result
    }

    /// Whether a token is an inserted `;`.
    public static func isInserted(_ token: Token) -> Bool {
        token.kind == .punct(.semicolon) && token.range.isEmpty
    }

    /// Tokens after which a line break ends the statement: identifiers,
    /// `_`, literals, some keywords, closing brackets, `?` and the tokens
    /// that close type argument lists.
    static func isEnding(_ kind: TokenKind) -> Bool {
        switch kind {
        case .lowerId, .upperId, .quotedId, .integer, .character, .string, .symbol:
            true
        case .keyword(let keyword):
            switch keyword {
            case .true, .false, .nil, .undef, .self, .return, .break, .continue, .abort: true
            default: false
            }
        case .punct(let punct):
            switch punct {
            case .underscore, .rightParen, .rightBracket, .rightBrace, .question: true
            default: false
            }
        case .op(let op):
            switch op {
            case .greater, .shiftRight, .shiftRightUnsigned: true
            default: false
            }
        case .endOfFile, .invalid:
            false
        }
    }

    /// Tokens that continue the previous line: binary operators except `-`,
    /// assignment operators, `.`, `,`, `=>`, `->`, closing brackets and
    /// some keywords.
    static func isContinuing(_ kind: TokenKind) -> Bool {
        switch kind {
        case .op(let op):
            switch op {
            case .minus, .tilde, .bang: false
            default: true  // the other binary and all assignment operators
            }
        case .punct(let punct):
            switch punct {
            case .dot, .comma, .fatArrow, .arrow, .rightParen, .rightBracket, .rightBrace: true
            default: false
            }
        case .keyword(let keyword):
            switch keyword {
            case .else, .is, .as, .at, .to, .via, .in, .from, .with: true
            default: false
            }
        default:
            false
        }
    }
}
