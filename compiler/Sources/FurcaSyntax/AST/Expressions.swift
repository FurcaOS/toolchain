// The nodes of grammar §4.8: expressions.

public struct Expr: Hashable, Sendable {
    public indirect enum Kind: Hashable, Sendable {
        case literal(Literal)
        case name(Ident)
        case `self`
        /// `-x`, `!x`, `~x`; `create B(…)` is `.create`.
        case unary(UnaryOperator, Expr)
        /// A binary operator from `||` down to `*` (§4.8).
        case binary(Operator, Expr, Expr)
        /// `x is T`.
        case `is`(Expr, TypeExpr)
        case call(Expr, args: [Argument])
        case member(Expr, Ident)
        case index(Expr, Expr)
        /// `(e)`: kept, so positions and the tuple rule stay visible.
        case paren(Expr)
        /// `(a, b)`.
        case tuple([Expr])
        /// `[a, b, ...rest]`.
        case list([Expr], rest: Expr?)
        /// `[k: v]`; `[:]` is the empty dictionary.
        case dict([DictEntry])
        case block(Block)
        /// `if c { } else …`; the else branch is a `.block` or an `.if`.
        case `if`(Condition, then: Block, else: Expr?)
        case match(Expr, arms: [MatchArm])
        /// `actor { … }`, a behavior value.
        case behavior(ActorBody)
        /// `fn (x) => x + 1` or `fn (x) { … }`.
        case lambda(params: [Param], returnType: TypeExpr?, body: FnBody)
        /// `await f(x)` or `await f(x) else e { … }`; only an initializer
        /// or a statement (§4.7).
        case await(Expr, else: AwaitElse?)
        /// An expression the parser could not read; it has reported an error.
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

public enum UnaryOperator: String, Hashable, Sendable {
    case negate = "-", not = "!", complement = "~", create
}

/// `label: value` or `value` in a call.
public struct Argument: Hashable, Sendable {
    public let range: SourceRange
    public let label: Ident?
    public let value: Expr

    public init(range: SourceRange, label: Ident?, value: Expr) {
        self.range = range
        self.label = label
        self.value = value
    }
}

public struct DictEntry: Hashable, Sendable {
    public let key: Expr
    public let value: Expr

    public init(key: Expr, value: Expr) {
        self.key = key
        self.value = value
    }
}

public struct MatchArm: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let pattern: Pattern
    public let guardExpr: Expr?
    public let body: Expr

    public init(id: NodeID, range: SourceRange, pattern: Pattern, guardExpr: Expr?, body: Expr) {
        self.id = id
        self.range = range
        self.pattern = pattern
        self.guardExpr = guardExpr
        self.body = body
    }
}

/// `else err { … }` after an `await`; `binding` is `nil` for `_`.
public struct AwaitElse: Hashable, Sendable {
    public let binding: Ident?
    public let block: Block

    public init(binding: Ident?, block: Block) {
        self.binding = binding
        self.block = block
    }
}
