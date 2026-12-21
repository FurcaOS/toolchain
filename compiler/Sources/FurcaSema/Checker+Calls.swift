import FurcaSyntax

extension Checker {
    mutating func checkCall(_ expr: Expr, callee: Expr, args: [Argument], expected: FType?) -> FType {
        if case .name = callee.kind, let ids = model.references[callee.id], let first = ids.first {
            switch model[first].kind {
            case .function:
                model.types[callee.id] = .error
                return callFunctions(expr, callee: callee, ids, args: args, receiver: nil, expected: expected)
            case .record, .actorType, .enumCase:
                model.targets[callee.id] = first
                return callConstructor(expr, first, args: args, expected: expected)
            default:
                break
            }
        }
        if case .member(let target, let name) = callee.kind {
            if let (owner, members) = staticMember(target: target, name: name) {
                model.targets[target.id] = owner
                return callStatic(expr, callee: callee, owner: owner, members: members, name: name, args: args,
                                  expected: expected)
            }
            let targetType = checkExpr(target, expected: nil)
            return callMember(expr, callee: callee, targetType: targetType, target: target, name: name, args: args,
                              expected: expected)
        }
        let calleeType = checkExpr(callee, expected: nil)
        switch calleeType {
        case .function(let params, let result):
            let infos = params.enumerated().map { ParamInfo(name: "#\($0.offset)", type: $0.element, hasDefault: false) }
            if let label = args.first(where: { $0.label != nil })?.label {
                error("a function value takes no argument names; remove '\(label.name):'", at: label.range)
            }
            let unlabeled = args.map { Argument(range: $0.range, label: nil, value: $0.value) }
            return applyArguments(expr, unlabeled, infos, result: result, typeParams: [], name: "the function",
                                  expected: expected)
        case .error:
            for arg in args { checkExpr(arg.value, expected: nil) }
            return .error
        case .any:
            for arg in args { checkExpr(arg.value, expected: nil) }
            _ = require(.any, fits: .function([], .any), at: callee.range)
            return .error
        default:
            for arg in args { checkExpr(arg.value, expected: nil) }
            if isCapabilityType(calleeType) {
                error("an actor is not called like a function; send it a message with 'send'", at: callee.range)
            } else {
                error("a value of type '\(describe(calleeType))' is not a function", at: callee.range)
            }
            return .error
        }
    }

    // MARK: Constructors and static members

    private mutating func callConstructor(_ expr: Expr, _ id: SymbolID, args: [Argument], expected: FType?) -> FType {
        let owner = model[id].kind == .enumCase ? model[id].parent! : id
        let typeParams = types.typeParams(of: owner)
        guard let (params, result) = constructor(id, typeArgs: nil) else { return .error }
        model.targets[expr.id] = id
        if model[id].kind == .enumCase, case .enumCase(let c) = model[id].decl, c.fields == nil {
            error("the case '\(model[id].name)' has no fields; write it without '(…)'", at: expr.range)
            return .error
        }
        return applyArguments(expr, args, params, result: result, typeParams: typeParams,
                              name: "'\(model[id].name)'", expected: expected)
    }

    private mutating func callStatic(_ expr: Expr, callee: Expr, owner: SymbolID, members: [SymbolID], name: Ident,
                                     args: [Argument], expected: FType?) -> FType {
        switch model[owner].kind {
        case .enumType:
            guard let member = members.first(where: { model[$0].kind == .enumCase }) else {
                error("the enum '\(model[owner].name)' has no case '\(name.name)'", at: name.range)
                for arg in args { checkExpr(arg.value, expected: nil) }
                return .error
            }
            model.targets[callee.id] = member
            return callConstructor(expr, member, args: args, expected: expected)
        case .module:
            guard let member = members.first else {
                for arg in args { checkExpr(arg.value, expected: nil) }
                if model.members[owner] == nil { return .any }  // a module in another language
                error("the module '\(model[owner].name)' exports no '\(name.name)'", at: name.range)
                return .error
            }
            model.targets[callee.id] = member
            switch model[member].kind {
            case .function:
                return callFunctions(expr, callee: callee, members, args: args, receiver: nil, expected: expected)
            case .record, .actorType:
                return callConstructor(expr, member, args: args, expected: expected)
            default:
                let type = symbolType(member)
                guard case .function(let params, let result) = type else {
                    error("'\(name.name)' is not a function", at: name.range)
                    return .error
                }
                let infos = params.enumerated().map { ParamInfo(name: "#\($0.offset)", type: $0.element, hasDefault: false) }
                return applyArguments(expr, args, infos, result: result, typeParams: [], name: "'\(name.name)'",
                                      expected: expected)
            }
        default:
            error("'\(model[owner].name).\(name.name)' is not a function", at: callee.range)
            for arg in args { checkExpr(arg.value, expected: nil) }
            return .error
        }
    }

    // MARK: Methods and selector messages

    /// The methods named `name` of a value of `type`, with the substitution
    /// of the type parameters of their owner: its own methods, then the
    /// methods of the protocols it conforms to, or of the bounds of a type
    /// parameter.
    func methods(of type: FType, named name: String) -> [(SymbolID, [SymbolID: FType])] {
        var result: [(SymbolID, [SymbolID: FType])] = []
        var visited: Set<SymbolID> = []
        func visit(_ type: FType) {
            switch type {
            case .nominal(let id, let args):
                guard visited.insert(id).inserted else { return }
                let map = Dictionary(uniqueKeysWithValues: zip(types.typeParams(of: id), args))
                for member in model.members(of: id, named: name) where model[member].kind == .function {
                    if !result.contains(where: { signatureKey($0.0) == signatureKey(member) }) {
                        result.append((member, map))
                    }
                }
                for supertype in types.declaredSupertypes(of: id) { visit(types.substitute(supertype, map)) }
            case .typeParam(let id):
                for bound in types.bounds(of: id) { visit(bound) }
            default:
                break
            }
        }
        visit(type)
        return result
    }

    /// The parameter types of a function or method, for comparing
    /// signatures (rule 27).
    func signatureKey(_ id: SymbolID) -> [String] {
        guard let fn = fnDecl(of: id) else { return [] }
        return fn.params.map { param in
            param.type.map { types.describe(types.type(of: $0, report: nil)) } ?? "?"
        }
    }

    /// The selector handlers named `name` that an actor of `type` answers:
    /// its own, then those of the protocols in its type.
    func selectorHandlers(of type: FType, named name: String) -> [SymbolID] {
        var result: [SymbolID] = []
        var visited: Set<SymbolID> = []
        func visit(_ id: SymbolID) {
            guard visited.insert(id).inserted else { return }
            result += model.members(of: id, named: name).filter { model[$0].kind == .handler }
            for case .nominal(let next, _) in types.declaredSupertypes(of: id) { visit(next) }
        }
        if case .nominal(let id, _) = type { visit(id) }
        return result
    }

    private mutating func callMember(_ expr: Expr, callee: Expr, targetType: FType, target: Expr, name: Ident,
                                     args: [Argument], expected: FType?) -> FType {
        if targetType == .error {
            for arg in args { checkExpr(arg.value, expected: nil) }
            return .error
        }
        if targetType == .any {
            for arg in args { checkExpr(arg.value, expected: nil) }
            _ = require(.any, fits: .actor, at: target.range)
            return .error
        }
        if isCapabilityType(targetType) {
            return selectorMessage(expr, targetType: targetType, target: target, name: name, args: args)
        }
        let candidates = methods(of: targetType, named: name.name)
        guard !candidates.isEmpty else {
            for arg in args { checkExpr(arg.value, expected: nil) }
            if case .nominal(let id, _) = targetType,
               model.members(of: id, named: name.name).contains(where: { model[$0].kind == .recordField }) {
                error("the field '\(name.name)' is not a function", at: name.range)
            } else {
                error("a value of type '\(describe(targetType))' has no method '\(name.name)'", at: name.range)
            }
            return .error
        }
        return callFunctions(expr, callee: callee, candidates.map(\.0), args: args, receiver: candidates[0].1,
                             expected: expected)
    }

    /// `target.name(args)` to an actor: a selector message, which may only
    /// follow `send` or `await` (grammar §6 rule 6).
    private mutating func selectorMessage(_ expr: Expr, targetType: FType, target: Expr, name: Ident,
                                          args: [Argument]) -> FType {
        let sent = pendingSelectorMessage == expr.id
        if !sent {
            error("a selector message such as '\(name.name)(…)' to an actor follows 'send' or 'await'", at: expr.range)
        }
        let handlers = selectorHandlers(of: targetType, named: name.name)
        guard !handlers.isEmpty else {
            for arg in args { checkExpr(arg.value, expected: nil) }
            error("the type '\(describe(targetType))' has no handler '\(name.name)'", at: name.range)
            return .error
        }
        model.selectorMessages.insert(expr.id)
        let chosen = chooseOverload(expr, handlers, args: args, name: name.name) { checker, id in
            guard case .handler(let h) = checker.model[id].decl, case .selector(_, let params, _) = h.head else { return [] }
            return params.map { ParamInfo(name: $0.name.name, type: checker.declaredType(of: $0, what: "parameter"),
                                          hasDefault: $0.defaultValue != nil) }
        }
        guard let chosen else { return .error }
        model.targets[expr.id] = chosen
        return sent ? .undef : .error
    }

    // MARK: Functions and overloads

    mutating func callFunctions(_ expr: Expr, callee: Expr, _ ids: [SymbolID], args: [Argument],
                                receiver: [SymbolID: FType]?, expected: FType?) -> FType {
        let name = model[ids[0]].name
        let paramsOf: (inout Checker, SymbolID) -> [ParamInfo] = { checker, id in
            guard let fn = checker.fnDecl(of: id) else { return [] }
            return fn.params.map {
                ParamInfo(name: $0.name.name,
                          type: checker.types.substitute(checker.declaredType(of: $0, what: "parameter"), receiver ?? [:]),
                          hasDefault: $0.defaultValue != nil)
            }
        }
        let chosen: SymbolID?
        if ids.count == 1 {
            chosen = ids[0]
        } else {
            chosen = chooseOverload(expr, ids, args: args, name: name, params: paramsOf) { checker, id in
                guard case .function(_, let result) = checker.functionType(id) else { return nil }
                return expected.map { checker.types.isSubtype(result, $0) } ?? true
            }
            guard chosen != nil else { return .error }
        }
        let id = chosen!
        model.targets[callee.id] = id
        model.targets[expr.id] = id
        let params = paramsOf(&self, id)
        guard case .function(_, let result) = functionType(id) else { return .error }
        if ids.count > 1 {
            // The arguments were checked while the overload was chosen.
            return types.substitute(result, receiver ?? [:])
        }
        return applyArguments(expr, args, params, result: types.substitute(result, receiver ?? [:]),
                              typeParams: types.typeParams(of: id), name: "'\(name)'", expected: expected)
    }

    /// Picks the one overload whose parameters fit the arguments (rule 27).
    private mutating func chooseOverload(_ expr: Expr, _ ids: [SymbolID], args: [Argument], name: String,
                                         params: (inout Checker, SymbolID) -> [ParamInfo],
                                         fitsExpected: (inout Checker, SymbolID) -> Bool? = { _, _ in nil }) -> SymbolID? {
        if ids.count == 1 {
            let infos = params(&self, ids[0])
            _ = applyArguments(expr, args, infos, result: .undef, typeParams: [], name: "'\(name)'", expected: nil)
            return ids[0]
        }
        let argTypes = args.map { checkExpr($0.value, expected: nil) }
        var fitting: [(SymbolID, [Int?])] = []
        for id in ids {
            let infos = params(&self, id)
            guard let order = matchArguments(args, to: infos, at: expr.range, report: false) else { continue }
            let fits = order.enumerated().allSatisfy { index, arg in
                arg.map { types.isSubtype(argTypes[$0], infos[index].type) } ?? true
            }
            if fits { fitting.append((id, order)) }
        }
        // The expected type picks among overloads that differ in results.
        if fitting.count > 1 {
            let byResult = fitting.filter { fitsExpected(&self, $0.0) ?? true }
            if !byResult.isEmpty { fitting = byResult }
        }
        // The most specific overload wins: one whose parameter types fit
        // those of every other.
        if fitting.count > 1 {
            let infos = fitting.map { params(&self, $0.0) }
            let best = infos.indices.filter { i in
                infos.indices.allSatisfy { j in
                    i == j || (infos[i].count == infos[j].count
                               && zip(infos[i], infos[j]).allSatisfy { types.isSubtype($0.type, $1.type) }
                               && !zip(infos[j], infos[i]).allSatisfy { types.isSubtype($0.type, $1.type) })
                }
            }
            if best.count == 1 { fitting = [fitting[best[0]]] }
        }
        switch fitting.count {
        case 1:
            model.argumentOrder[expr.id] = fitting[0].1
            return fitting[0].0
        case 0:
            let given = argTypes.map(describe).joined(separator: ", ")
            error("no '\(name)' takes arguments of the types (\(given))", at: expr.range)
            return nil
        default:
            error("the call of '\(name)' is ambiguous: \(fitting.count) of its overloads fit these arguments", at: expr.range)
            return nil
        }
    }

    // MARK: Arguments

    /// Matches the arguments of a call to parameters: first by position,
    /// then by name (grammar §4.2). Returns, for each parameter, the index
    /// of its argument, or `nil` where the default value is used.
    mutating func matchArguments(_ args: [Argument], to params: [ParamInfo], at range: SourceRange,
                        report: Bool) -> [Int?]? {
        var errors: [(String, SourceRange)] = []
        var order = [Int?](repeating: nil, count: params.count)
        var position = 0
        var named = false
        for (index, arg) in args.enumerated() {
            if let label = arg.label {
                named = true
                guard let slot = params.firstIndex(where: { $0.name == label.name }) else {
                    errors.append(("there is no parameter '\(label.name)'", label.range))
                    continue
                }
                if order[slot] != nil {
                    errors.append(("the parameter '\(label.name)' is given twice", label.range))
                    continue
                }
                order[slot] = index
            } else {
                if named {
                    errors.append(("an argument by position follows one by name", arg.range))
                    continue
                }
                guard position < params.count else {
                    errors.append(("too many arguments: \(params.count) expected", arg.range))
                    break
                }
                order[position] = index
                position += 1
            }
        }
        for (slot, param) in params.enumerated() where order[slot] == nil && !param.hasDefault {
            let shown = param.name.hasPrefix("#") ? "argument \(slot + 1)" : "'\(param.name)'"
            errors.append(("missing the argument \(shown)", range))
        }
        if report, !errors.isEmpty { reportMessages = errors }
        return errors.isEmpty ? order : nil
    }

    /// Checks the arguments of a call against its parameters, infers the
    /// type arguments of a generic callee from left to right (§4.10), and
    /// returns the result type.
    mutating func applyArguments(_ expr: Expr, _ args: [Argument], _ params: [ParamInfo], result: FType,
                                 typeParams: [SymbolID], name: String, expected: FType?) -> FType {
        reportMessages = []
        guard let order = matchArguments(args, to: params, at: expr.range, report: true) else {
            for (message, range) in reportMessages { error(message, at: range) }
            for arg in args { checkExpr(arg.value, expected: nil) }
            return typeParams.isEmpty ? result : .error
        }
        model.argumentOrder[expr.id] = order
        var map: [SymbolID: FType] = [:]
        let generic = Set(typeParams)
        for (slot, argIndex) in order.enumerated() {
            guard let argIndex else { continue }
            let arg = args[argIndex]
            // A binding to a type with `Never` in it, from `[]` or a case
            // without fields, is widened by later arguments, so it does not
            // decide their types.
            let paramType = types.substitute(params[slot].type, map.filter { !containsNever($0.value) })
            if generic.isEmpty || !mentions(paramType, generic) {
                checkExpr(arg.value, expected: paramType)
            } else {
                let argType = checkExpr(arg.value, expected: lambdaHint(paramType, generic))
                unify(paramType, argType, &map, generic)
                require(argType, fits: types.substitute(paramType, map), at: arg.value.range)
            }
        }
        guard !generic.isEmpty else { return result }
        // The expected type gives only what the arguments left open.
        if let expected {
            var fromExpected: [SymbolID: FType] = [:]
            unify(result, expected, &fromExpected, generic)
            map.merge(fromExpected) { fromArguments, _ in fromArguments }
        }
        var typeArgs: [FType] = []
        for param in typeParams {
            guard let inferred = map[param] else {
                error("the type '\(model[param].name)' of \(name) cannot be inferred from the arguments", at: expr.range)
                typeArgs.append(.error)
                continue
            }
            typeArgs.append(inferred)
            for bound in types.bounds(of: param) where !types.isSubtype(inferred, types.substitute(bound, map)) {
                error("\(types.subject(inferred)) does not conform to '\(describe(bound))', the bound of '\(model[param].name)'",
                      at: expr.range)
            }
        }
        model.typeArguments[expr.id] = typeArgs
        map.merge(zip(typeParams, typeArgs).map { $0 }) { a, _ in a }
        return types.substitute(result, map)
    }

    /// The expected type for an argument whose parameter type still names
    /// type parameters: a function type with what is known, so that a
    /// lambda gets the types of its parameters (§4.10).
    private func lambdaHint(_ paramType: FType, _ generic: Set<SymbolID>) -> FType? {
        guard case .function(let params, let result) = paramType, !params.contains(where: { mentions($0, generic) }) else {
            return nil
        }
        // A result that still names type parameters is inferred from the
        // body: `Any` asks nothing of it.
        return .function(params, mentions(result, generic) ? .any : result)
    }

    func containsNever(_ type: FType) -> Bool {
        switch type {
        case .never: return true
        case .nominal(_, let args), .tuple(let args): return args.contains(where: containsNever)
        case .behavior(let x), .list(let x), .optional(let x): return containsNever(x)
        case .pair(let a, let b), .dict(let a, let b), .requestor(let a, let b), .service(let a, let b):
            return containsNever(a) || containsNever(b)
        case .function(let ps, let r): return ps.contains(where: containsNever) || containsNever(r)
        default: return false
        }
    }

    func mentions(_ type: FType, _ params: Set<SymbolID>) -> Bool {
        switch type {
        case .typeParam(let id): return params.contains(id)
        case .nominal(_, let args), .tuple(let args): return args.contains { mentions($0, params) }
        case .behavior(let x), .list(let x), .optional(let x): return mentions(x, params)
        case .pair(let a, let b), .dict(let a, let b), .requestor(let a, let b), .service(let a, let b):
            return mentions(a, params) || mentions(b, params)
        case .function(let ps, let r): return ps.contains { mentions($0, params) } || mentions(r, params)
        default: return false
        }
    }

    /// Binds the type parameters in `pattern` so that `actual` fits it.
    func unify(_ pattern: FType, _ actual: FType, _ map: inout [SymbolID: FType], _ generic: Set<SymbolID>) {
        switch (pattern, actual) {
        case (.typeParam(let id), _) where generic.contains(id):
            guard actual != .never, actual != .error else { return }
            map[id] = map[id].map { types.join($0, actual) } ?? actual
        case (.list(let p), .list(let a)), (.behavior(let p), .behavior(let a)):
            unify(p, a, &map, generic)
        case (.optional(let p), .optional(let a)):
            unify(p, a, &map, generic)
        case (.optional(let p), _) where actual != .undef:
            unify(p, actual, &map, generic)
        case (.tuple(let ps), .tuple(let as_)) where ps.count == as_.count:
            for (p, a) in zip(ps, as_) { unify(p, a, &map, generic) }
        case (.dict(let pk, let pv), .dict(let ak, let av)), (.pair(let pk, let pv), .pair(let ak, let av)),
             (.requestor(let pk, let pv), .requestor(let ak, let av)), (.service(let pk, let pv), .service(let ak, let av)):
            unify(pk, ak, &map, generic)
            unify(pv, av, &map, generic)
        case (.function(let pp, let pr), .function(let ap, let ar)) where pp.count == ap.count:
            for (p, a) in zip(pp, ap) { unify(p, a, &map, generic) }
            unify(pr, ar, &map, generic)
        case (.nominal(let pid, let pargs), .nominal(let aid, let aargs)) where pid == aid:
            for (p, a) in zip(pargs, aargs) { unify(p, a, &map, generic) }
        default:
            break
        }
    }
}
