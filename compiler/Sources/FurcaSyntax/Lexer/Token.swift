/// A token of the lexical grammar (grammar §3).
public struct Token: Hashable, Sendable {
    public let kind: TokenKind
    /// Code-point offsets into the source file.
    public let range: Range<Int>
    /// Whether a line break, or a block comment that spans one, comes
    /// between the previous token and this one; semicolon insertion
    /// (grammar §3.3) looks at it.
    public let followsLineBreak: Bool

    public init(_ kind: TokenKind, _ range: Range<Int>, followsLineBreak: Bool) {
        self.kind = kind
        self.range = range
        self.followsLineBreak = followsLineBreak
    }
}

public enum TokenKind: Hashable, Sendable {
    /// `[a-z_][A-Za-z0-9_]*`, not a keyword and not `_` alone.
    case lowerId
    /// `[A-Z][A-Za-z0-9_]*`.
    case upperId
    /// `` `name` ``; the name is the text between the backticks.
    case quotedId
    case keyword(Keyword)
    /// A decimal or radix literal (grammar §3.5). Whether the value fits
    /// the fixnums of the target is checked later, after unary minus.
    case integer(UInt64)
    /// `'A'`: the code point.
    case character(Unicode.Scalar)
    /// `"hi"`: the code points, escapes resolved.
    case string([Unicode.Scalar])
    /// `#name`; the name is the text after `#`.
    case symbol
    case op(Operator)
    case punct(Punctuator)
    case endOfFile
    /// Text that is no token; the lexer has reported an error for it.
    case invalid
}

public enum Keyword: String, CaseIterable, Hashable, Sendable {
    case abort, actor, `as`, assert, at, await
    case become, boot, `break`, `case`, const, `continue`
    case create, `else`, emit, `enum`, event, export, `false`
    case fn, `for`, from, `if`, `import`, `in`, `is`, `let`
    case match, mixin, `nil`, on, `protocol`, record
    case `return`, `self`, send, test, to, `true`, type
    case undef, `var`, via, `while`, with
}

public enum Operator: String, CaseIterable, Hashable, Sendable {
    case plus = "+", minus = "-", star = "*", slash = "/", percent = "%"
    case ampersand = "&", bar = "|", caret = "^", tilde = "~", bang = "!"
    case shiftLeft = "<<", shiftRight = ">>", shiftRightUnsigned = ">>>"
    case and = "&&", or = "||", pipe = "|>"
    case equal = "==", notEqual = "!=", less = "<", lessEqual = "<="
    case greater = ">", greaterEqual = ">="
    case assign = "=", plusAssign = "+=", minusAssign = "-=", starAssign = "*="
    case slashAssign = "/=", percentAssign = "%=", ampersandAssign = "&="
    case barAssign = "|=", caretAssign = "^=", shiftLeftAssign = "<<="
    case shiftRightAssign = ">>=", shiftRightUnsignedAssign = ">>>="
}

public enum Punctuator: String, CaseIterable, Hashable, Sendable {
    case leftParen = "(", rightParen = ")", leftBracket = "[", rightBracket = "]"
    case leftBrace = "{", rightBrace = "}", comma = ",", semicolon = ";"
    case colon = ":", dot = ".", ellipsis = "...", arrow = "->", fatArrow = "=>"
    case question = "?", dollar = "$", underscore = "_"
}
