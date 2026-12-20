import FurcaSyntax

/// The types of grammar §4.10. `Char` is a `Fixnum` and `String` a
/// `List<Fixnum>`, so neither has a case of its own.
public indirect enum FType: Hashable, Sendable {
    case any, bool, fixnum, symbol, undef, actor, sponsor, type
    /// A record, enum, protocol or actor declared by a program, with its
    /// type arguments. A protocol or an actor used as a type is a
    /// capability (§4.10).
    case nominal(SymbolID, [FType])
    /// `Behavior<P>`: code plus state that is not yet an actor (§4.5).
    case behavior(FType)
    case pair(FType, FType)
    /// `(A, B, C)`: the pair chain `A,(B,C)`.
    case tuple([FType])
    case list(FType)
    case dict(FType, FType)
    case optional(FType)
    case function([FType], FType)
    case requestor(FType, FType)
    case service(FType, FType)
    case typeParam(SymbolID)
    /// The type of an expression that does not complete, such as `abort`
    /// or `return`: a subtype of every type.
    case never
    /// The type of an expression with an error that has been reported; it
    /// fits everywhere, so that one error is not reported again.
    case error

    public static let string = FType.list(.fixnum)

    /// Whether `undef` is a value of the type.
    public var admitsUndef: Bool {
        switch self {
        case .undef, .optional, .any, .error, .never: true
        default: false
        }
    }

    /// The type without the `undef` of an optional.
    public var unwrapped: FType {
        if case .optional(let inner) = self { return inner }
        return self
    }

    /// `T?` without nesting: `T??` is `T?`, and `Any?` and `Undef?` are
    /// themselves.
    public static func optionalOf(_ type: FType) -> FType {
        switch type {
        case .optional, .any, .undef, .error, .never: type
        default: .optional(type)
        }
    }
}
