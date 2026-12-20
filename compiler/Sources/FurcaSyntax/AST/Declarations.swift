// The nodes of grammar §4.1 to §4.6: modules, imports and declarations.

/// A source file (grammar §4.1).
public struct Module: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let imports: [ImportDecl]
    public let items: [TopItem]

    public init(id: NodeID, range: SourceRange, imports: [ImportDecl], items: [TopItem]) {
        self.id = id
        self.range = range
        self.imports = imports
        self.items = items
    }
}

public struct ImportDecl: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// `import std from "…"`.
        case module(local: Ident, from: ModuleRef)
        /// `import { a, b as c: T } from …`.
        case items([ImportItem], from: ModuleRef)
        /// `import collections.list`.
        case package(PackagePath)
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

public struct ImportItem: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let name: Ident
    public let alias: Ident?
    public let type: TypeExpr?

    public init(id: NodeID, range: SourceRange, name: Ident, alias: Ident?, type: TypeExpr?) {
        self.id = id
        self.range = range
        self.name = name
        self.alias = alias
        self.type = type
    }
}

public enum ModuleRef: Hashable, Sendable {
    /// A URL or path for the loader, as written between the quotes.
    case string(String, SourceRange)
    case package(PackagePath)
}

/// `a.b.c`.
public struct PackagePath: Hashable, Sendable {
    public let range: SourceRange
    public let segments: [Ident]

    public init(range: SourceRange, segments: [Ident]) {
        self.range = range
        self.segments = segments
    }
}

/// A declaration at the top of a module, possibly exported.
public struct TopItem: Hashable, Sendable {
    public let isExported: Bool
    public let decl: Decl

    public init(isExported: Bool, decl: Decl) {
        self.isExported = isExported
        self.decl = decl
    }
}

public struct Decl: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case const(ConstDecl)
        case typeAlias(TypeAliasDecl)
        case fn(FnDecl)
        case record(RecordDecl)
        case `enum`(EnumDecl)
        case `protocol`(ProtocolDecl)
        case projection(ProjectionDecl)
        case mixin(MixinDecl)
        case actor(ActorDecl)
        case boot(BootDecl)
        case test(TestDecl)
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

// MARK: Constants, type aliases and functions (§4.2)

public struct ConstDecl: Hashable, Sendable {
    public let name: Ident
    public let type: TypeExpr?
    public let value: Expr

    public init(name: Ident, type: TypeExpr?, value: Expr) {
        self.name = name
        self.type = type
        self.value = value
    }
}

public struct TypeAliasDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    public let type: TypeExpr

    public init(name: Ident, typeParams: [TypeParam], type: TypeExpr) {
        self.name = name
        self.typeParams = typeParams
        self.type = type
    }
}

/// `T` or `T: HasArea & Hash`.
public struct TypeParam: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let name: Ident
    public let bounds: [NamedType]

    public init(id: NodeID, range: SourceRange, name: Ident, bounds: [NamedType]) {
        self.id = id
        self.range = range
        self.name = name
        self.bounds = bounds
    }
}

/// A function, method or protocol method. Protocol methods without a
/// default have no body.
public struct FnDecl: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let name: Ident
    public let typeParams: [TypeParam]
    public let params: [Param]
    public let returnType: TypeExpr?
    public let body: FnBody?

    public init(id: NodeID, range: SourceRange, name: Ident, typeParams: [TypeParam],
                params: [Param], returnType: TypeExpr?, body: FnBody?) {
        self.id = id
        self.range = range
        self.name = name
        self.typeParams = typeParams
        self.params = params
        self.returnType = returnType
        self.body = body
    }
}

/// A parameter, a record or enum case field, or an actor state parameter.
public struct Param: Hashable, Sendable {
    /// `var` and `let` mark actor state parameters (§4.5).
    public enum Binding: Hashable, Sendable {
        case plain, `let`, `var`
    }

    public let id: NodeID
    public let range: SourceRange
    public let binding: Binding
    public let name: Ident
    public let type: TypeExpr?
    public let defaultValue: Expr?

    public init(id: NodeID, range: SourceRange, binding: Binding = .plain, name: Ident,
                type: TypeExpr?, defaultValue: Expr?) {
        self.id = id
        self.range = range
        self.binding = binding
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
    }
}

public enum FnBody: Hashable, Sendable {
    case block(Block)
    /// `= expression`.
    case expr(Expr)
}

// MARK: Records and enums (§4.3)

public struct RecordDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    /// `nil` without a field list; `[]` for `()`.
    public let fields: [Param]?
    public let conformances: [NamedType]
    public let methods: [FnDecl]

    public init(name: Ident, typeParams: [TypeParam], fields: [Param]?,
                conformances: [NamedType], methods: [FnDecl]) {
        self.name = name
        self.typeParams = typeParams
        self.fields = fields
        self.conformances = conformances
        self.methods = methods
    }
}

public struct EnumDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    public let conformances: [NamedType]
    public let cases: [EnumCase]
    public let methods: [FnDecl]

    public init(name: Ident, typeParams: [TypeParam], conformances: [NamedType],
                cases: [EnumCase], methods: [FnDecl]) {
        self.name = name
        self.typeParams = typeParams
        self.conformances = conformances
        self.cases = cases
        self.methods = methods
    }
}

public struct EnumCase: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let name: Ident
    /// `nil` without a field list.
    public let fields: [Param]?

    public init(id: NodeID, range: SourceRange, name: Ident, fields: [Param]?) {
        self.id = id
        self.range = range
        self.name = name
        self.fields = fields
    }
}

// MARK: Protocols (§4.4)

public struct ProtocolDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    public let tagBase: TagBase?
    public let conformances: [NamedType]
    public let members: [ProtocolMember]

    public init(name: Ident, typeParams: [TypeParam], tagBase: TagBase?,
                conformances: [NamedType], members: [ProtocolMember]) {
        self.name = name
        self.typeParams = typeParams
        self.tagBase = tagBase
        self.conformances = conformances
        self.members = members
    }
}

/// `at -1`: the first tag of the protocol's block.
public struct TagBase: Hashable, Sendable {
    public let range: SourceRange
    public let negative: Bool
    public let magnitude: UInt64

    public init(range: SourceRange, negative: Bool, magnitude: UInt64) {
        self.range = range
        self.negative = negative
        self.magnitude = magnitude
    }
}

public enum ProtocolMember: Hashable, Sendable {
    case method(FnDecl)
    /// A handler signature; its body, if any, is a default.
    case handler(Handler)
    case event(EventDecl)
}

public struct EventDecl: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let name: Ident
    public let params: [Param]

    public init(id: NodeID, range: SourceRange, name: Ident, params: [Param]) {
        self.id = id
        self.range = range
        self.name = name
        self.params = params
    }
}

/// `protocol CellReader = Cell { read }`.
public struct ProjectionDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    public let base: NamedType
    public let members: [Ident]

    public init(name: Ident, typeParams: [TypeParam], base: NamedType, members: [Ident]) {
        self.name = name
        self.typeParams = typeParams
        self.base = base
        self.members = members
    }
}

// MARK: Actors, mixins and handlers (§4.5)

public struct ActorDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    /// `nil` without a state parameter list.
    public let stateParams: [Param]?
    public let conformances: [NamedType]
    public let mixins: [NamedType]
    public let body: ActorBody

    public init(name: Ident, typeParams: [TypeParam], stateParams: [Param]?,
                conformances: [NamedType], mixins: [NamedType], body: ActorBody) {
        self.name = name
        self.typeParams = typeParams
        self.stateParams = stateParams
        self.conformances = conformances
        self.mixins = mixins
        self.body = body
    }
}

public struct MixinDecl: Hashable, Sendable {
    public let name: Ident
    public let typeParams: [TypeParam]
    public let conformances: [NamedType]
    public let body: ActorBody

    public init(name: Ident, typeParams: [TypeParam], conformances: [NamedType], body: ActorBody) {
        self.name = name
        self.typeParams = typeParams
        self.conformances = conformances
        self.body = body
    }
}

/// The body of an actor, a mixin or a behavior expression.
public struct ActorBody: Hashable, Sendable {
    public let range: SourceRange
    public let members: [ActorMember]

    public init(range: SourceRange, members: [ActorMember]) {
        self.range = range
        self.members = members
    }
}

public enum ActorMember: Hashable, Sendable {
    case field(FieldDecl)
    case method(FnDecl)
    case handler(Handler)
}

/// `var count = 0` in an actor body.
public struct FieldDecl: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let isVar: Bool
    public let name: Ident
    public let type: TypeExpr?
    public let value: Expr

    public init(id: NodeID, range: SourceRange, isVar: Bool, name: Ident, type: TypeExpr?, value: Expr) {
        self.id = id
        self.range = range
        self.isVar = isVar
        self.name = name
        self.type = type
        self.value = value
    }
}

/// `on read() -> Any { … }`, `on timer.tick(count: Fixnum) { … }` or
/// `on (cust is Actor, n is Fixnum) { … }`.
public struct Handler: Hashable, Sendable {
    public enum Head: Hashable, Sendable {
        case selector(name: Ident, params: [Param], returnType: TypeExpr?)
        case event(source: Ident, name: Ident, params: [Param])
        case pattern(Pattern)
    }

    public let id: NodeID
    public let range: SourceRange
    public let head: Head
    public let guardExpr: Expr?
    /// `nil` only for handler signatures in protocols.
    public let body: Block?

    public init(id: NodeID, range: SourceRange, head: Head, guardExpr: Expr?, body: Block?) {
        self.id = id
        self.range = range
        self.head = head
        self.guardExpr = guardExpr
        self.body = body
    }
}

// MARK: Entry points (§4.6)

public struct BootDecl: Hashable, Sendable {
    public let parameter: Pattern
    public let body: Block

    public init(parameter: Pattern, body: Block) {
        self.parameter = parameter
        self.body = body
    }
}

public struct TestDecl: Hashable, Sendable {
    public enum Name: Hashable, Sendable {
        case ident(Ident)
        case string(String, SourceRange)
    }

    public let name: Name
    public let parameter: Pattern?
    public let body: Block

    public init(name: Name, parameter: Pattern?, body: Block) {
        self.name = name
        self.parameter = parameter
        self.body = body
    }
}
