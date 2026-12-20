import FurcaSyntax

/// A declared name: an index into `SemanticModel.symbols`.
public struct SymbolID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let index: Int

    public init(_ index: Int) { self.index = index }

    public static func < (lhs: SymbolID, rhs: SymbolID) -> Bool { lhs.index < rhs.index }
    public var description: String { "#\(index)" }
}

/// The predefined types of grammar §4.10.
public enum BuiltinType: String, CaseIterable, Hashable, Sendable {
    case any = "Any", bool = "Bool", fixnum = "Fixnum", char = "Char", string = "String"
    case symbol = "Symbol", pair = "Pair", list = "List", dict = "Dict", actor = "Actor"
    case behavior = "Behavior", requestor = "Requestor", service = "Service"
    case sponsor = "Sponsor", type = "Type", undef = "Undef"

    /// The number of type arguments that the type takes.
    public var arity: Int {
        switch self {
        case .list, .behavior: 1
        case .pair, .dict, .requestor, .service: 2
        default: 0
        }
    }
}

public enum SymbolKind: Hashable, Sendable {
    case builtinType(BuiltinType)
    case constant, function, record, enumType, enumCase, protocolType, projection
    case actorType, mixin, typeAlias, typeParam
    /// A parameter of a function, lambda, handler or event.
    case parameter
    /// A `let` or `var` variable or a pattern binding.
    case local
    case recordField, stateParam, actorField
    /// A selector handler of an actor or mixin, or a handler member of a protocol.
    case handler
    case event
    /// `import std from "…"`: a module whose members are `Any`.
    case module
    /// A name imported from a module in another uFork language.
    case importedValue

    /// Whether the name denotes a type.
    public var isType: Bool {
        switch self {
        case .builtinType, .record, .enumType, .protocolType, .projection, .actorType, .mixin,
             .typeAlias, .typeParam:
            true
        default:
            false
        }
    }

    /// Whether a closure that uses the name copies it (grammar §6 rule 7).
    public var isCapturable: Bool {
        switch self {
        case .parameter, .local, .recordField, .stateParam, .actorField: true
        default: false
        }
    }
}

/// The syntax that declares a symbol.
public enum SymbolDecl: Hashable, Sendable {
    case decl(Decl)
    case fn(FnDecl)
    case param(Param)
    case enumCase(EnumCase)
    case field(FieldDecl)
    case typeParam(TypeParam)
    case handler(Handler)
    case event(EventDecl)
    case pattern(Pattern)
    case stmt(Stmt)
    case importItem(ImportItem)
    case importDecl(ImportDecl)
    /// The error binding of `await … else err { … }`.
    case awaitFailure(Expr)
}

public struct Symbol: Hashable, Sendable {
    public let id: SymbolID
    public let name: String
    public let kind: SymbolKind
    /// The position of the name in its file, `nil` for the prelude.
    public let range: SourceRange?
    public let decl: SymbolDecl?
    /// The record, enum, protocol, actor or mixin of a member.
    public var parent: SymbolID?
    /// `var` parameters, fields and variables.
    public var isMutable: Bool
    public var isExported: Bool
    /// The module that declares the symbol: `nil` for the module being
    /// compiled and the prelude.
    public var origin: String?
}
