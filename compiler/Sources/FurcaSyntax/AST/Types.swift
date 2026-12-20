// The nodes of grammar §4.10: types.

public struct TypeExpr: Hashable, Sendable {
    public indirect enum Kind: Hashable, Sendable {
        case named(NamedType)
        /// `fn(A, B) -> R`.
        case function(params: [TypeExpr], result: TypeExpr)
        /// `T?`.
        case optional(TypeExpr)
        /// `(A, B)`; `(A)` is `A` itself.
        case tuple([TypeExpr])
        /// `[T]`.
        case list(TypeExpr)
        /// `[K: V]`.
        case dict(key: TypeExpr, value: TypeExpr)
        /// A type the parser could not read; it has reported an error.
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

/// `Fixnum`, `List<T>` or `std.build.Package`: module segments, a type
/// name and type arguments.
public struct NamedType: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let modulePath: [Ident]
    public let name: Ident
    public let args: [TypeExpr]

    public init(id: NodeID, range: SourceRange, modulePath: [Ident] = [], name: Ident, args: [TypeExpr] = []) {
        self.id = id
        self.range = range
        self.modulePath = modulePath
        self.name = name
        self.args = args
    }
}
