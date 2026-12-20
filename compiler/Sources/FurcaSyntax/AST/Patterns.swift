// The nodes of grammar §4.9: patterns.

public struct Pattern: Hashable, Sendable {
    public indirect enum Kind: Hashable, Sendable {
        /// `_`.
        case wildcard
        /// A `LowerId`, which binds the value.
        case binding(Ident)
        case literal(Literal)
        /// `$Cell.read`: the tag of a selector.
        case tagPath([Ident])
        /// `$(expression)`: the value of a constant expression.
        case tagExpr(Expr)
        /// `Circle(_, r)`, `Shape.Empty`, `std.build.Profile.Debug`; `args`
        /// is `nil` without parentheses.
        case constructor(path: [Ident], args: [PatternArg]?)
        /// `(a, b)`; `(p)` is `p` itself.
        case tuple([Pattern])
        /// `[x, ...rest]`.
        case list([Pattern], rest: Pattern?)
        /// `a | b`.
        case or([Pattern])
        /// `p as name`.
        case `as`(Pattern, Ident)
        /// `p is T`.
        case typed(Pattern, TypeExpr)
        /// A pattern the parser could not read; it has reported an error.
        case error
    }

    public let id: NodeID
    public let range: SourceRange
    public let kind: Kind

    public init(id: NodeID, range: SourceRange, kind: Kind) {
        self.id = id
        self.range = range
        self.kind = kind
    }
}

/// `label: pattern` or `pattern` in a constructor pattern.
public struct PatternArg: Hashable, Sendable {
    public let range: SourceRange
    public let label: Ident?
    public let pattern: Pattern

    public init(range: SourceRange, label: Ident?, pattern: Pattern) {
        self.range = range
        self.label = label
        self.pattern = pattern
    }
}
