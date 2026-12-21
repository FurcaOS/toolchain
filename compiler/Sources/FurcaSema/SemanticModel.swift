import FurcaSyntax

/// The result of semantic analysis: side tables keyed by `NodeID`
/// (design: "Syntax tree and side tables"). The syntax tree itself is not
/// changed.
/// The request that an `await` sends, which the static type of its
/// callee decides (grammar §4.7), and the type of the reply.
public enum AwaitKind: Hashable, Sendable {
    /// `k,args`, or just `k` without arguments.
    case service(reply: FType)
    /// `tag,k,request` to a selector handler with a reply type.
    case selector(handler: SymbolID, reply: FType)
    /// `to_cancel,k,input`, answered by `#t,output` or `#f,error`.
    case requestor(reply: FType)

    public var reply: FType {
        switch self {
        case .service(let reply), .selector(_, let reply), .requestor(let reply): reply
        }
    }

    /// Whether the reply may be an error: only a requestor's may.
    public var canFail: Bool {
        if case .requestor = self { return true }
        return false
    }
}

public struct SemanticModel: Sendable {
    public internal(set) var symbols: [Symbol] = []
    /// The symbol that a declaration node declares, such as a `Decl`, a
    /// `Param`, a `FnDecl` or a binding `Pattern`.
    public internal(set) var declared: [NodeID: SymbolID] = [:]
    /// The symbols that a name refers to: an `Expr.name`, a `NamedType` or
    /// an assignment. Several symbols are an overload set.
    public internal(set) var references: [NodeID: [SymbolID]] = [:]
    /// The local names that a lambda, behavior expression or local
    /// function copies from enclosing scopes, in order of first use.
    public internal(set) var captures: [NodeID: [SymbolID]] = [:]
    /// The members of records, enums, protocols, actors and mixins, by name.
    public internal(set) var members: [SymbolID: [String: [SymbolID]]] = [:]
    /// The members in declaration order.
    public internal(set) var memberOrder: [SymbolID: [SymbolID]] = [:]
    /// The symbols of the prelude, by name.
    public internal(set) var prelude: [String: SymbolID] = [:]
    /// The top-level symbols of the compiled module, by name.
    public internal(set) var topLevel: [String: [SymbolID]] = [:]

    // MARK: Tables of the type checker

    /// The type of every expression and pattern.
    public internal(set) var types: [NodeID: FType] = [:]
    /// The types of variables, parameters, fields and functions.
    public internal(set) var symbolTypes: [SymbolID: FType] = [:]
    /// The declaration that a name, member access, call or constructor
    /// pattern denotes after overloads and members are resolved: a
    /// function, field, method, handler, record, enum case or tag.
    public internal(set) var targets: [NodeID: SymbolID] = [:]
    /// For each call, the argument that gives each parameter, by position;
    /// `nil` where the default value is used.
    public internal(set) var argumentOrder: [NodeID: [Int?]] = [:]
    /// The type arguments that a call of a generic function infers.
    public internal(set) var typeArguments: [NodeID: [FType]] = [:]
    /// Selector messages `target.name(args)` (grammar §4.5).
    public internal(set) var selectorMessages: Set<NodeID> = []
    /// The patterns of `if let` and `while let` that test a `T?` for
    /// `undef` before they match its `T` (§4.10).
    public internal(set) var unwrappingPatterns: Set<NodeID> = []
    /// The values of constants, by declaration symbol (group 27).
    public internal(set) var constantValues: [SymbolID: ConstValue] = [:]
    /// How each `await` expression asks for its reply (grammar §4.7).
    public internal(set) var awaits: [NodeID: AwaitKind] = [:]

    public init() {}

    public subscript(id: SymbolID) -> Symbol { symbols[id.index] }

    public func members(of owner: SymbolID, named name: String) -> [SymbolID] {
        members[owner]?[name] ?? []
    }

    mutating func add(name: String, kind: SymbolKind, range: SourceRange?, decl: SymbolDecl?,
                      parent: SymbolID? = nil, isMutable: Bool = false, origin: String? = nil) -> SymbolID {
        let id = SymbolID(symbols.count)
        symbols.append(Symbol(id: id, name: name, kind: kind, range: range, decl: decl, parent: parent,
                              isMutable: isMutable, isExported: false, origin: origin))
        if let parent {
            members[parent, default: [:]][name, default: []].append(id)
            memberOrder[parent, default: []].append(id)
        }
        return id
    }

    mutating func setExported(_ id: SymbolID) {
        symbols[id.index].isExported = true
    }
}
