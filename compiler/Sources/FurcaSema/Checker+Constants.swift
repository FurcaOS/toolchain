import FurcaSyntax

/// Grammar §6 rule 2: the value of a `const` is computed when the module
/// is compiled.
extension Checker {
    mutating func evaluateConstants(_ module: Module) {
        for item in module.items {
            guard case .const(let constant) = item.decl.kind, let id = model.declared[item.decl.id] else { continue }
            _ = constantValue(id, constant)
        }
    }

    private mutating func constantValue(_ id: SymbolID, _ constant: ConstDecl) -> ConstValue? {
        if let known = model.constantValues[id] { return known }
        guard inProgress.insert(id).inserted else { return nil }
        defer { inProgress.remove(id) }
        guard let value = evaluate(constant.value) else { return nil }
        model.constantValues[id] = value
        return value
    }

    private mutating func notConstant(_ expr: Expr) -> ConstValue? {
        error("the value of a constant is known when the module is compiled: literals, collections and records of "
              + "constants, and references to constants, functions and behaviors (rule 2)", at: expr.range)
        return nil
    }

    private mutating func evaluate(_ expr: Expr) -> ConstValue? {
        switch expr.kind {
        case .literal(let literal):
            switch literal {
            case .integer(let magnitude, let negative): return fixnum(magnitude, negative: negative)
            case .character(let scalar): return .fixnum(Int64(scalar.value))
            case .string(let scalars): return .string(scalars)
            case .symbol(let name): return .symbol(name)
            case .bool(let value): return .bool(value)
            case .nil: return .nil
            case .undef: return .undef
            }
        case .unary(.negate, let operand):
            // Unary minus is folded into the constant.
            if case .literal(.integer(let magnitude, let negative)) = operand.kind {
                return fixnum(magnitude, negative: !negative)
            }
            guard let value = evaluate(operand) else { return nil }
            guard case .fixnum(let n) = resolved(value) else { return notConstant(expr) }
            return .fixnum(-n)
        case .paren(let inner):
            return evaluate(inner)
        case .tuple(let elements):
            let values = elements.compactMap { evaluate($0) }
            return values.count == elements.count ? .tuple(values) : nil
        case .list(let elements, let rest):
            let values = elements.compactMap { evaluate($0) }
            guard values.count == elements.count else { return nil }
            guard let rest else { return values.isEmpty ? .nil : .list(values, rest: nil) }
            guard let tail = evaluate(rest) else { return nil }
            return .list(values, rest: tail)
        case .dict(let entries):
            let keys = entries.compactMap { evaluate($0.key) }
            let values = entries.compactMap { evaluate($0.value) }
            guard keys.count == entries.count, values.count == entries.count else { return nil }
            return .dict(keys, values)
        case .name, .member:
            guard let target = model.targets[expr.id] ?? model.references[expr.id]?.first else { return nil }
            switch model[target].kind {
            case .constant:
                // A constant of this module is folded; one of another
                // module is linked by reference.
                if model[target].origin == nil, case .decl(let decl) = model[target].decl,
                   case .const(let constant) = decl.kind {
                    _ = constantValue(target, constant)
                }
                return .reference(target)
            case .function, .enumCase, .actorType, .importedValue:
                return .reference(target)
            default:
                return notConstant(expr)
            }
        case .call(_, let args):
            guard let target = model.targets[expr.id] else { return notConstant(expr) }
            switch model[target].kind {
            case .record, .enumCase, .actorType: break
            default: return notConstant(expr)
            }
            let order = model.argumentOrder[expr.id] ?? args.indices.map { $0 }
            var fields: [ConstValue] = []
            for (slot, argIndex) in order.enumerated() {
                if let argIndex {
                    guard let value = evaluate(args[argIndex].value) else { return nil }
                    fields.append(value)
                } else if let value = defaultValue(of: target, slot: slot).flatMap({ evaluate($0) }) {
                    fields.append(value)
                } else {
                    return nil
                }
            }
            return .record(target, fields)
        case .error:
            return nil
        default:
            return notConstant(expr)
        }
    }

    /// The value of a reference to a constant of this module.
    private func resolved(_ value: ConstValue) -> ConstValue {
        guard case .reference(let id) = value, let known = model.constantValues[id] else { return value }
        return resolved(known)
    }

    private func defaultValue(of target: SymbolID, slot: Int) -> Expr? {
        let params: [Param] = switch model[target].decl {
        case .enumCase(let c): c.fields ?? []
        case .decl(let decl):
            switch decl.kind {
            case .record(let r): r.fields ?? []
            case .actor(let a): a.stateParams ?? []
            default: []
            }
        default: []
        }
        return slot < params.count ? params[slot].defaultValue : nil
    }

    private func fixnum(_ magnitude: UInt64, negative: Bool) -> ConstValue {
        if negative {
            return .fixnum(magnitude >= UInt64(1) << 63 ? Int64.min : -Int64(magnitude))
        }
        return .fixnum(magnitude > UInt64(Int64.max) ? Int64.max : Int64(magnitude))
    }
}
