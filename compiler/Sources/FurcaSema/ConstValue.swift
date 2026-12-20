/// A value computed at compile time (grammar §6 rule 2).
public indirect enum ConstValue: Hashable, Sendable {
    case fixnum(Int64)
    case bool(Bool)
    case undef
    case `nil`
    case symbol(String)
    /// A string: a list of code points.
    case string([Unicode.Scalar])
    case tuple([ConstValue])
    case list([ConstValue], rest: ConstValue?)
    case dict([ConstValue], [ConstValue])
    /// A record or enum case with its field values.
    case record(SymbolID, [ConstValue])
    /// A reference to a function, a behavior, an enum case without fields
    /// or another constant.
    case reference(SymbolID)
}
