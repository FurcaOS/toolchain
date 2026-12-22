import FurcaSyntax

/// Types of declarations, the conversion of type expressions to `FType`
/// and the subtype relation of grammar §4.10.
public struct TypeSystem {
    let model: SemanticModel
    let file: SourceFile

    public init(model: SemanticModel, file: SourceFile) {
        self.model = model
        self.file = file
    }

    // MARK: Names of types

    public func describe(_ type: FType) -> String {
        switch type {
        case .any: "Any"
        case .bool: "Bool"
        case .fixnum: "Fixnum"
        case .symbol: "Symbol"
        case .undef: "Undef"
        case .actor: "Actor"
        case .sponsor: "Sponsor"
        case .type: "Type"
        case .nominal(let id, let args):
            args.isEmpty ? model[id].name : "\(model[id].name)<\(args.map(describe).joined(separator: ", "))>"
        case .behavior(let p): p == .actor ? "Behavior" : "Behavior<\(describe(p))>"
        case .pair(let h, let t): "Pair<\(describe(h)), \(describe(t))>"
        case .tuple(let elements): "(\(elements.map(describe).joined(separator: ", ")))"
        case .list(let element): "[\(describe(element))]"
        case .dict(let key, let value): "[\(describe(key)): \(describe(value))]"
        case .optional(let inner):
            if case .function = inner { "(\(describe(inner)))?" } else { "\(describe(inner))?" }
        case .function(let params, let result):
            "fn(\(params.map(describe).joined(separator: ", "))) -> \(describe(result))"
        case .requestor(let i, let o): "Requestor<\(describe(i)), \(describe(o))>"
        case .service(let a, let r): "Service<\(describe(a)), \(describe(r))>"
        case .typeParam(let id): model[id].name
        case .never: "Never"
        case .error: "<error>"
        }
    }

    // MARK: Declarations

    /// The type parameters of a generic declaration.
    public func typeParams(of id: SymbolID) -> [SymbolID] {
        guard case .decl(let decl) = model[id].decl else {
            if case .fn(let fn) = model[id].decl { return fn.typeParams.compactMap { model.declared[$0.id] } }
            return []
        }
        let params: [TypeParam] = switch decl.kind {
        case .typeAlias(let t): t.typeParams
        case .fn(let f): f.typeParams
        case .record(let r): r.typeParams
        case .enum(let e): e.typeParams
        case .protocol(let p): p.typeParams
        case .projection(let p): p.typeParams
        case .actor(let a): a.typeParams
        case .mixin(let m): m.typeParams
        default: []
        }
        return params.compactMap { model.declared[$0.id] }
    }

    /// The protocols and actors that a record, enum, protocol or actor
    /// declares after its colon (grammar §6 rule 21), with its own type
    /// parameters in them.
    public func declaredSupertypes(of id: SymbolID) -> [FType] {
        guard case .decl(let decl) = model[id].decl else { return [] }
        let named: [NamedType] = switch decl.kind {
        case .record(let r): r.conformances
        case .enum(let e): e.conformances
        case .protocol(let p): p.conformances
        case .actor(let a): a.conformances + a.mixins
        case .mixin(let m): m.conformances
        default: []
        }
        return named.map { type(of: $0, report: nil) }
    }

    /// The bounds of a type parameter (grammar §6 rule 17).
    public func bounds(of param: SymbolID) -> [FType] {
        guard case .typeParam(let decl) = model[param].decl else { return [] }
        return decl.bounds.map { type(of: $0, report: nil) }
    }

    // MARK: Type expressions

    /// Reports an error of a type expression.
    public typealias Report = (String, SourceRange) -> Void

    public func type(of expr: TypeExpr, report: Report?) -> FType {
        switch expr.kind {
        case .named(let named): return type(of: named, report: report)
        case .function(let params, let result):
            return .function(params.map { type(of: $0, report: report) }, type(of: result, report: report))
        case .optional(let inner): return .optionalOf(type(of: inner, report: report))
        case .tuple(let elements): return .tuple(elements.map { type(of: $0, report: report) })
        case .list(let element): return .list(type(of: element, report: report))
        case .dict(let key, let value): return .dict(type(of: key, report: report), type(of: value, report: report))
        case .error: return .error
        }
    }

    public func type(of named: NamedType, report: Report?) -> FType {
        let args = named.args.map { type(of: $0, report: report) }
        guard let id = model.references[named.id]?.first else {
            // Unresolved (reported already), or a type of a module in
            // another language, which is `Any` (grammar §4.1).
            return named.modulePath.isEmpty ? .error : .any
        }
        let symbol = model[id]
        func arity(_ expected: Int) -> Bool {
            guard args.count == expected else {
                let noun = expected == 1 ? "type argument" : "type arguments"
                report?("'\(symbol.name)' takes \(expected) \(noun), not \(args.count)", named.range)
                return false
            }
            return true
        }
        switch symbol.kind {
        case .builtinType(let builtin):
            // `Behavior` alone means `Behavior<Actor>` (§4.5).
            if builtin == .behavior && args.isEmpty { return .behavior(.actor) }
            guard arity(builtin.arity) else { return .error }
            switch builtin {
            case .any: return .any
            case .bool: return .bool
            case .fixnum, .char: return .fixnum
            case .string: return .string
            case .symbol: return .symbol
            case .pair: return .pair(args[0], args[1])
            case .list: return .list(args[0])
            case .dict: return .dict(args[0], args[1])
            case .actor: return .actor
            case .behavior: return .behavior(args[0])
            case .requestor: return .requestor(args[0], args[1])
            case .service: return .service(args[0], args[1])
            case .sponsor: return .sponsor
            case .type: return .type
            case .undef: return .undef
            }
        case .typeParam:
            guard arity(0) else { return .error }
            return .typeParam(id)
        case .typeAlias:
            let params = typeParams(of: id)
            guard arity(params.count), case .decl(let decl) = symbol.decl,
                  case .typeAlias(let alias) = decl.kind else { return .error }
            return substitute(type(of: alias.type, report: report), Dictionary(uniqueKeysWithValues: zip(params, args)))
        case .record, .enumType, .protocolType, .projection, .actorType, .mixin:
            let params = typeParams(of: id)
            guard arity(params.count) else { return .error }
            // Rule 17: the arguments conform to the bounds.
            let map = Dictionary(uniqueKeysWithValues: zip(params, args))
            for (param, arg) in zip(params, args) where arg != .error {
                for bound in bounds(of: param) where !isSubtype(arg, substitute(bound, map)) {
                    report?("\(subject(arg)) does not conform to '\(describe(bound))', the bound of '\(model[param].name)'",
                            named.range)
                }
            }
            return .nominal(id, args)
        default:
            return .error
        }
    }

    /// A type for the start of a message: "the record 'R'" for a
    /// declared type, "'Fixnum'" for others.
    func subject(_ type: FType) -> String {
        guard case .nominal(let id, _) = type else { return "'\(describe(type))'" }
        let kind = switch model[id].kind {
        case .record: "the record "
        case .enumType: "the enum "
        case .actorType: "the actor "
        case .protocolType: "the protocol "
        default: ""
        }
        return "\(kind)'\(describe(type))'"
    }

    /// Replaces type parameters by types.
    public func substitute(_ type: FType, _ map: [SymbolID: FType]) -> FType {
        guard !map.isEmpty else { return type }
        let s = { substitute($0, map) }
        switch type {
        case .typeParam(let id): return map[id] ?? type
        case .nominal(let id, let args): return .nominal(id, args.map(s))
        case .behavior(let p): return .behavior(s(p))
        case .pair(let h, let t): return .pair(s(h), s(t))
        case .tuple(let elements): return .tuple(elements.map(s))
        case .list(let element): return .list(s(element))
        case .dict(let key, let value): return .dict(s(key), s(value))
        case .optional(let inner): return .optionalOf(s(inner))
        case .function(let params, let result): return .function(params.map(s), s(result))
        case .requestor(let i, let o): return .requestor(s(i), s(o))
        case .service(let a, let r): return .service(s(a), s(r))
        default: return type
        }
    }

    // MARK: Subtyping

    /// Whether a value of type `a` can be used where `b` is expected
    /// (grammar §4.10).
    public func isSubtype(_ a: FType, _ b: FType) -> Bool {
        var visited: Set<SymbolID> = []
        return isSubtype(a, b, &visited)
    }

    private func isSubtype(_ a: FType, _ b: FType, _ visited: inout Set<SymbolID>) -> Bool {
        if a == b { return true }
        switch (a, b) {
        case (.error, _), (_, .error), (.never, _), (_, .any): return true
        case (_, .optional(let inner)):
            if a == .undef { return true }
            if case .optional(let other) = a { return isSubtype(other, inner, &visited) }
            return isSubtype(a, inner, &visited)
        case (.typeParam(let p), _):
            return bounds(of: p).contains { isSubtype($0, b, &visited) }
        case (.nominal(let id, _), .actor):
            return isCapability(id)
        case (.list(let x), .list(let y)), (.behavior(let x), .behavior(let y)):
            return isSubtype(x, y, &visited)
        case (.pair(let h1, let t1), .pair(let h2, let t2)):
            return isSubtype(h1, h2, &visited) && isSubtype(t1, t2, &visited)
        case (.tuple(let x), .tuple(let y)):
            return x.count == y.count && zip(x, y).allSatisfy { isSubtype($0, $1, &visited) }
        case (.tuple(let x), .pair(let h, let t)):
            guard x.count >= 2 else { return false }
            let tail: FType = x.count == 2 ? x[1] : .tuple(Array(x.dropFirst()))
            return isSubtype(x[0], h, &visited) && isSubtype(tail, t, &visited)
        case (.dict(let k1, let v1), .dict(let k2, let v2)):
            return k1 == k2 && isSubtype(v1, v2, &visited)
        case (.function(let p1, let r1), .function(let p2, let r2)):
            return p1.count == p2.count && zip(p2, p1).allSatisfy { isSubtype($0, $1, &visited) }
                && isSubtype(r1, r2, &visited)
        case (.requestor(let i1, let o1), .requestor(let i2, let o2)),
             (.service(let i1, let o1), .service(let i2, let o2)):
            return isSubtype(i2, i1, &visited) && isSubtype(o1, o2, &visited)
        case (.requestor, .actor), (.service, .actor):
            return true
        case (.nominal(let x, let xArgs), .nominal(let y, let yArgs)):
            // Declared generic types are invariant (§4.10). A type argument
            // `Never` is that of a case without fields, which holds no value
            // of the parameter and so is a value of every instance.
            if x == y { return zip(xArgs, yArgs).allSatisfy { $0 == $1 || $0 == .never } }
            guard visited.insert(x).inserted else { return false }
            defer { visited.remove(x) }
            let map = Dictionary(uniqueKeysWithValues: zip(typeParams(of: x), xArgs))
            return declaredSupertypes(of: x).contains { isSubtype(substitute($0, map), b, &visited) }
        default:
            return false
        }
    }

    /// Whether values of the nominal type are actors: protocols and actors.
    func isCapability(_ id: SymbolID) -> Bool {
        switch model[id].kind {
        case .protocolType, .projection, .actorType: true
        default: false
        }
    }

    /// The closest common supertype of two types, for the branches of an
    /// `if` or a `match` (§4.10).
    public func join(_ a: FType, _ b: FType) -> FType {
        if isSubtype(a, b) { return b }
        if isSubtype(b, a) { return a }
        if a == .undef { return .optionalOf(b) }
        if b == .undef { return .optionalOf(a) }
        if case .optional(let x) = a { return .optionalOf(join(x, b.unwrapped)) }
        if case .optional(let y) = b { return .optionalOf(join(a, y)) }
        switch (a, b) {
        case (.list(let x), .list(let y)): return .list(join(x, y))
        case (.tuple(let xs), .tuple(let ys)) where xs.count == ys.count:
            // Tuples are covariant: the join of each element.
            return .tuple(zip(xs, ys).map { join($0, $1) })
        case (.nominal(let x, _), .nominal(let y, _)):
            // A protocol that both declare, in the order of the first.
            var visited: Set<SymbolID> = []
            for candidate in allSupertypes(of: a, &visited) where isSubtype(b, candidate) {
                return candidate
            }
            if isCapability(x) && isCapability(y) { return .actor }
            return .any
        default:
            return .any
        }
    }

    private func allSupertypes(of type: FType, _ visited: inout Set<SymbolID>) -> [FType] {
        guard case .nominal(let id, let args) = type, visited.insert(id).inserted else { return [] }
        let map = Dictionary(uniqueKeysWithValues: zip(typeParams(of: id), args))
        var result: [FType] = []
        for supertype in declaredSupertypes(of: id).map({ substitute($0, map) }) {
            result.append(supertype)
            result += allSupertypes(of: supertype, &visited)
        }
        return result
    }
}
