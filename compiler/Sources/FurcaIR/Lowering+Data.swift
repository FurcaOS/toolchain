import FurcaSema
import FurcaSyntax

/// Data: literals, strings, symbols, tuples, lists, dicts, records and
/// enum cases (grammar §7).
extension Lowering {
    /// The IR value of a compile-time constant.
    func constant(of value: ConstValue) -> IRValue {
        switch value {
        case .fixnum(let n): return .fixnum(n)
        case .bool(let b): return b ? .true : .false
        case .undef: return .undef
        case .nil: return .nil
        case .symbol(let name): return .atom(name)
        case .string(let scalars): return .string(scalars)
        case .tuple(let elements): return tuple(elements.map(constant))
        case .list(let elements, let rest): return .list(elements.map(constant), tail: rest.map(constant) ?? .nil)
        case .dict(let keys, let values):
            return zip(keys, values).reversed().reduce(IRValue.nil) { next, entry in
                .dict(key: constant(of: entry.0), value: constant(of: entry.1), next: next)
            }
        case .record(let id, let fields):
            if model[id].kind == .actorType {
                return .pair(ref(id), .list(fields.map(constant)))
            }
            return .quad(t: .ref(IRRef(name: typeName(id))), fields: packedFields(fields.map(constant)))
        case .reference(let id):
            return ref(id)
        }
    }

    /// The pairs `a,b,c` of a tuple.
    func tuple(_ elements: [IRValue]) -> IRValue {
        guard let last = elements.last else { return .nil }
        return elements.dropLast().reversed().reduce(last) { .pair($1, $0) }
    }

    /// The fields of a quad: up to three, the third a pair-list of the
    /// rest beyond three (grammar §7).
    func packedFields(_ fields: [IRValue]) -> [IRValue] {
        guard fields.count > 3 else { return fields }
        return [fields[0], fields[1], .list(Array(fields[2...]))]
    }

    func literal(_ literal: Literal) -> IRValue {
        switch literal {
        case .integer(let magnitude, let negative):
            let value = magnitude > UInt64(Int64.max) ? Int64.max : Int64(magnitude)
            return .fixnum(negative ? -value : value)
        case .character(let scalar): return .fixnum(Int64(scalar.value))
        case .string(let scalars): return .string(scalars)
        case .symbol(let name): return .atom(name)
        case .bool(let b): return b ? .true : .false
        case .nil: return .nil
        case .undef: return .undef
        }
    }

    // MARK: Building data at run time

    /// Turns the top `count` items, pushed left to right, into the pairs
    /// of a tuple, or of a list when `tail` is on top of them.
    mutating func buildPairs(_ count: Int, debug range: SourceRange?) {
        for _ in 0..<count - 1 {
            builder.emit(.roll(2), debug: range)
            builder.emit(.pair(1), debug: range)
        }
    }

    mutating func lowerTuple(_ elements: [Expr], debug range: SourceRange) {
        for element in elements { lowerExpr(element) }
        buildPairs(elements.count, debug: range)
    }

    mutating func lowerList(_ elements: [Expr], rest: Expr?, debug range: SourceRange) {
        if elements.isEmpty {
            if let rest { lowerExpr(rest) } else { builder.emit(.push(.nil), debug: range) }
            return
        }
        for element in elements { lowerExpr(element) }
        if let rest { lowerExpr(rest) } else { builder.emit(.push(.nil), debug: range) }
        buildPairs(elements.count + 1, debug: range)
    }

    mutating func lowerDict(_ entries: [DictEntry], debug range: SourceRange) {
        builder.emit(.push(.nil), debug: range)
        for entry in entries {
            lowerExpr(entry.key)
            lowerExpr(entry.value)
            builder.emit(.dict(.set), debug: range)
        }
    }

    /// Builds a quad of the custom type `type` from the top `count`
    /// fields, pushed in order.
    mutating func buildQuad(type: IRValue, fields count: Int, debug range: SourceRange?) {
        if count > 3 {
            // The fields beyond the second go into a list in Z.
            builder.emit(.push(.nil), debug: range)
            buildPairs(count - 1, debug: range)
        }
        let stored = min(count, 3)
        reverse(stored, debug: range)
        builder.emit(.push(type), debug: range)
        builder.emit(.quad(stored + 1), debug: range)
    }

    /// Replaces the quad on top of the stack by its field `index` of
    /// `count`.
    mutating func selectField(_ index: Int, of count: Int, debug range: SourceRange?) {
        let arity = min(count, 3)
        let stored = count > 3 ? min(index, 2) : index
        builder.emit(.quad(-(arity + 1)), debug: range)
        builder.emit(.drop(1), debug: range)  // the type
        let position = stored + 1  // X is on top
        if position > 1 { builder.emit(.roll(position), debug: range) }
        dropUnder(arity - 1, debug: range)
        if count > 3, index >= 2 {
            builder.emit(.nth(index - 1), debug: range)
        }
    }

    /// The value of a constructor call: a record, an enum case with
    /// fields, or the behavior of an actor.
    mutating func lowerConstruction(_ expr: Expr, target: SymbolID, args: [Argument]) {
        let params = constructorParams(target)
        let order = model.argumentOrder[expr.id] ?? args.indices.map { $0 }
        for (slot, argIndex) in order.enumerated() {
            if let argIndex {
                lowerExpr(args[argIndex].value)
            } else if slot < params.count, let value = params[slot].defaultValue {
                lowerExpr(value)
            } else {
                builder.emit(.push(.undef), debug: expr.range)
            }
        }
        if model[target].kind == .actorType {
            lowerBehaviorValue(target, arguments: order.count, debug: expr.range)
        } else {
            buildQuad(type: .ref(IRRef(name: typeName(target))), fields: order.count, debug: expr.range)
        }
    }

    func constructorParams(_ id: SymbolID) -> [Param] {
        switch model[id].decl {
        case .enumCase(let c): return c.fields ?? []
        case .decl(let decl):
            switch decl.kind {
            case .record(let r): return r.fields ?? []
            case .actor(let a): return a.stateParams ?? []
            default: return []
            }
        default: return []
        }
    }

    /// The index of field `name` of a record or enum case, and the
    /// number of its fields.
    func fieldIndex(_ owner: SymbolID, _ name: String) -> (Int, Int)? {
        let params = constructorParams(owner)
        guard let index = params.firstIndex(where: { $0.name.name == name }) else { return nil }
        return (index, params.count)
    }
}
