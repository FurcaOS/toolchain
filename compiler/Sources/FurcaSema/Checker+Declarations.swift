import FurcaSyntax

extension Checker {
    /// Grammar §6 rule 17: the bounds of a type parameter are protocols.
    mutating func checkTypeParams(_ params: [TypeParam]) {
        for param in params {
            for bound in param.bounds {
                let type = type(of: bound)
                guard case .nominal(let id, _) = type else {
                    if type != .error {
                        error("the bound '\(describe(type))' of '\(param.name.name)' is not a protocol (rule 17)", at: bound.range)
                    }
                    continue
                }
                if model[id].kind != .protocolType && model[id].kind != .projection {
                    error("the bound '\(describe(type))' of '\(param.name.name)' is not a protocol (rule 17)", at: bound.range)
                }
            }
        }
    }

    /// Conformances and required members (rules 21, 22 and 26).
    mutating func checkConformances(_ module: Module) {
        for item in module.items {
            let decl = item.decl
            guard let id = model.declared[decl.id] else { continue }
            let (what, conformances): (String, [NamedType]) = switch decl.kind {
            case .record(let r): ("record", r.conformances)
            case .enum(let e): ("enum", e.conformances)
            case .actor(let a): ("actor", a.conformances)
            case .protocol(let p): ("protocol", p.conformances)
            default: ("", [])
            }
            for conformance in conformances {
                let type = types.type(of: conformance, report: nil)
                guard case .nominal(let target, let args) = type else {
                    // Rule 18: an actor may be a requestor or a service.
                    switch type {
                    case .requestor, .service: if what == "actor" { continue }
                    default: break
                    }
                    if type != .error {
                        error("the \(what) '\(model[id].name)' conforms only to protocols, not to '\(describe(type))' (rule 21)",
                              at: conformance.range)
                    }
                    continue
                }
                switch model[target].kind {
                case .projection:
                    break
                case .protocolType:
                    if what != "protocol" { checkRequirements(of: id, what: what, protocol: target, args: args, at: conformance.range) }
                case .actorType where what == "actor":
                    checkActorConformance(id, to: target, at: conformance.range)
                case .actorType:
                    error("only an actor names an actor after the colon (rule 26)", at: conformance.range)
                default:
                    error("the \(what) '\(model[id].name)' conforms only to protocols, not to '\(describe(type))' (rule 21)",
                          at: conformance.range)
                }
            }
        }
    }

    /// The members of `proto` and of the protocols it declares, with the
    /// types of their type parameters.
    private func protocolMembers(_ proto: SymbolID, _ args: [FType]) -> [(SymbolID, [SymbolID: FType])] {
        var result: [(SymbolID, [SymbolID: FType])] = []
        var visited: Set<SymbolID> = []
        func visit(_ id: SymbolID, _ map: [SymbolID: FType]) {
            guard visited.insert(id).inserted else { return }
            for member in model.memberOrder[id] ?? [] { result.append((member, map)) }
            for case .nominal(let next, let nextArgs) in types.declaredSupertypes(of: id) {
                let nextMap = Dictionary(uniqueKeysWithValues: zip(types.typeParams(of: next),
                                                                   nextArgs.map { types.substitute($0, map) }))
                visit(next, nextMap)
            }
        }
        visit(proto, Dictionary(uniqueKeysWithValues: zip(types.typeParams(of: proto), args)))
        return result
    }

    /// The signature of a method or selector handler: its name, the types
    /// of its parameters and its result.
    private mutating func signature(_ member: SymbolID, _ map: [SymbolID: FType]) -> (params: [FType], result: FType?)? {
        switch model[member].decl {
        case .handler(let h):
            guard case .selector(_, let params, let returnType) = h.head else { return nil }
            return (params.map { types.substitute(declaredType(of: $0, what: "parameter"), map) },
                    returnType.map { types.substitute(type(of: $0), map) })
        default:
            guard let fn = fnDecl(of: member) else { return nil }
            return (fn.params.map { types.substitute(declaredType(of: $0, what: "parameter"), map) },
                    fn.returnType.map { types.substitute(type(of: $0), map) })
        }
    }

    private func hasBody(_ member: SymbolID) -> Bool {
        switch model[member].decl {
        case .handler(let h): return h.body != nil
        default: return fnDecl(of: member)?.body != nil
        }
    }

    /// The methods and handlers of `type` itself and of its mixins.
    private func ownMembers(of type: SymbolID, named name: String) -> [SymbolID] {
        var result = model.members(of: type, named: name).filter { [.function, .handler].contains(model[$0].kind) }
        for case .nominal(let mixin, _) in types.declaredSupertypes(of: type) where model[mixin].kind == .mixin {
            result += model.members(of: mixin, named: name).filter { [.function, .handler].contains(model[$0].kind) }
        }
        return result
    }

    /// Whether `candidate` implements `required` (rule 27): same kind, name,
    /// parameter types and result.
    private mutating func implements(_ candidate: SymbolID, _ required: SymbolID, _ map: [SymbolID: FType]) -> Bool {
        guard model[candidate].kind == model[required].kind,
              let have = signature(candidate, [:]), let want = signature(required, map) else { return false }
        guard have.params.count == want.params.count,
              zip(have.params, want.params).allSatisfy({ types.isSubtype($1, $0) && types.isSubtype($0, $1) })
        else { return false }
        guard let wanted = want.result else { return true }
        guard let had = have.result else { return model[candidate].kind == .function }
        return types.isSubtype(had, wanted)
    }

    private func memberDescription(_ member: SymbolID) -> String {
        let kind = model[member].kind == .handler ? "handler" : "method"
        return "the \(kind) '\(model[member].name)'"
    }

    /// Rule 22: a type implements every member of a protocol it declares
    /// that has no default implementation.
    private mutating func checkRequirements(of type: SymbolID, what: String, protocol proto: SymbolID, args: [FType],
                                            at range: SourceRange) {
        for (member, map) in protocolMembers(proto, args) where !hasBody(member) {
            guard [.function, .handler].contains(model[member].kind) else { continue }
            let candidates = ownMembers(of: type, named: model[member].name)
            if candidates.contains(where: { implements($0, member, map) }) { continue }
            let reason = candidates.isEmpty ? "" : "; the \(what)'s '\(model[member].name)' has another signature"
            error("the \(what) '\(model[type].name)' does not implement \(memberDescription(member)) of '\(model[proto].name)'\(reason) (rule 22)",
                  at: range)
        }
    }

    /// Rule 26: an actor that names an actor implements its handlers, and
    /// conformances between actors form no cycle.
    private mutating func checkActorConformance(_ actor: SymbolID, to target: SymbolID, at range: SourceRange) {
        var seen: Set<SymbolID> = [actor]
        var queue = [target]
        while let next = queue.popLast() {
            if !seen.insert(next).inserted {
                if next == actor {
                    error("the conformances of the actor '\(model[actor].name)' form a cycle (rule 26)", at: range)
                    return
                }
                continue
            }
            for case .nominal(let more, _) in types.declaredSupertypes(of: next) where model[more].kind == .actorType {
                queue.append(more)
            }
        }
        for member in model.memberOrder[target] ?? [] where model[member].kind == .handler {
            guard case .handler(let h) = model[member].decl, case .selector = h.head else { continue }
            let candidates = ownMembers(of: actor, named: model[member].name)
            if !candidates.contains(where: { implements($0, member, [:]) }) {
                error("the actor '\(model[actor].name)' does not implement \(memberDescription(member)) of '\(model[target].name)' (rule 26)",
                      at: range)
            }
        }
    }

    /// Rule 10: a literal fits the fixnums of the target.
    mutating func checkFixnum(_ magnitude: UInt64, negative: Bool, at range: SourceRange) {
        let limit = UInt64(1) << UInt64(fixnumBits - 1)
        let fits = negative ? magnitude <= limit : magnitude < limit
        if !fits {
            error("the literal does not fit a \(fixnumBits)-bit fixnum (rule 10)", at: range)
        }
    }
}
