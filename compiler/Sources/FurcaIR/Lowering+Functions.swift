import FurcaSema
import FurcaSyntax

/// Functions and calls (grammar §7): a call pushes the arguments and the
/// return address and enters the code; the function leaves its value in
/// place of the arguments and returns with `jump`. A function value is a
/// closure `code,env`, whose code takes the arguments, the return address
/// and the list of captured values.
extension Lowering {
    /// Whether a function is a method of a record or enum, which takes
    /// its receiver as a first argument.
    func takesReceiver(_ id: SymbolID) -> Bool {
        guard let parent = model[id].parent else { return false }
        return model[parent].kind == .record || model[parent].kind == .enumType
    }

    /// The variables that a local function captures. It takes them as
    /// parameters after its own (lambda lifting): a call by name pushes
    /// them, and inside the function, a recursive call finds them bound
    /// to those parameters.
    func liftedCaptures(_ id: SymbolID) -> [SymbolID] {
        guard model[id].parent == nil, case .fn(let fn) = model[id].decl else { return [] }
        return model.captures[fn.id] ?? []
    }

    /// Pushes the captured values of a local function for a call: the
    /// last first, so that the first lies next to the return address.
    mutating func pushCaptures(_ captured: [SymbolID], debug range: SourceRange?) {
        for id in captured.reversed() {
            if let local = local(id) { load(local, debug: range) } else { builder.emit(.push(ref(id)), debug: range) }
        }
    }

    mutating func lowerFunction(_ fn: FnDecl, id: SymbolID) {
        guard let body = fn.body else { return }
        let saved = (scopes, frame, receiver, builder.state)
        let hasReceiver = takesReceiver(id)
        let captured = liftedCaptures(id)
        let own = fn.params.count + (hasReceiver ? 1 : 0)
        let arguments = own + captured.count
        scopes = [[:]]
        receiver = hasReceiver ? .stack(0) : nil
        frame = Frame(kind: .function(arguments: arguments))
        for (index, param) in fn.params.enumerated() {
            if let symbol = model.declared[param.id] { bind(symbol, .stack(index + (hasReceiver ? 1 : 0))) }
        }
        for (offset, symbol) in captured.enumerated() {
            bind(symbol, .stack(own + captured.count - 1 - offset))
        }
        builder.begin(depth: arguments + 1)
        let entry = InstrID(builder.module.instructions.count)
        entries[id] = entry
        builder.define(names[id]!, .instr(entry), debug: fn.range)
        lowerFunctionBody(body)
        (scopes, frame, receiver) = (saved.0, saved.1, saved.2)
        builder.restore(saved.3)
    }

    mutating func lowerFunctionBody(_ body: FnBody) {
        switch body {
        case .expr(let expr):
            lowerExpr(expr)
            if builder.isReachable { lowerReturn(debug: expr.range) }
        case .block(let block):
            lowerBlock(block, value: true)
            if builder.isReachable { lowerReturn(debug: block.range) }
        }
    }

    /// With the value of the function on top, returns to the caller.
    mutating func lowerReturn(debug range: SourceRange) {
        guard case .function(let arguments) = frame.kind else { return }
        let below = builder.depth - 1
        if below > 0 { builder.emit(.roll(-(below + 1)), debug: range) }
        let above = below - arguments - 1  // items above the return address
        if above > 0 { builder.emit(.drop(above), debug: range) }
        if arguments > 0 {
            builder.emit(.roll(-(arguments + 1)), debug: range)
            builder.emit(.drop(arguments), debug: range)
        }
        builder.emit(.jump, debug: range)
    }

    // MARK: Calls

    mutating func lowerCall(_ expr: Expr, callee: Expr, args: [Argument]) {
        if model.selectorMessages.contains(expr.id) {
            lowerSelectorMessage(expr, callee: callee, args: args)
            return
        }
        if let target = model.targets[expr.id] {
            switch model[target].kind {
            case .record, .enumCase, .actorType:
                lowerConstruction(expr, target: target, args: args)
                return
            case .function:
                var receiverExpr: Expr? = nil
                if case .member(let base, _) = callee.kind, takesReceiver(target) { receiverExpr = base }
                if receiverExpr == nil, takesReceiver(target), let receiver {
                    // A method called by its plain name inside another.
                    load(receiver, debug: expr.range)
                } else if let receiverExpr {
                    lowerExpr(receiverExpr)
                }
                lowerArguments(expr, args: args, params: fnParams(target))
                let captured = liftedCaptures(target)
                pushCaptures(captured, debug: expr.range)
                let pushed = builder.emit(.push(.undef), debug: expr.range)
                let depth = builder.depth - 1 - fnParams(target).count - (takesReceiver(target) ? 1 : 0)
                    - captured.count
                builder.link(to: ref(target))
                builder.beginReturn(depth: depth + 1, returnAddresses: [pushed])
                return
            default:
                break
            }
        }
        // A function value: a closure `code,env`.
        lowerArguments(expr, args: args, params: [])
        lowerClosureCall(callee, arguments: args.count, debug: expr.range)
    }

    /// Calls the closure that `callee` evaluates to, with `arguments`
    /// already on the stack.
    mutating func lowerClosureCall(_ callee: Expr, arguments: Int, debug range: SourceRange) {
        let pushed = builder.emit(.push(.undef), debug: range)
        lowerExpr(callee)
        builder.emit(.part(1), debug: range)  // env, then code on top
        let depth = builder.depth - 3 - arguments
        builder.emit(.jump, debug: range)
        builder.beginReturn(depth: depth + 1, returnAddresses: [pushed])
    }

    func fnParams(_ id: SymbolID) -> [Param] {
        switch model[id].decl {
        case .fn(let fn): return fn.params
        case .decl(let decl):
            if case .fn(let fn) = decl.kind { return fn.params }
            return []
        default: return []
        }
    }

    /// Pushes the arguments of a call in the order of the parameters, with
    /// default values where an argument is missing.
    mutating func lowerArguments(_ expr: Expr, args: [Argument], params: [Param]) {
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
    }

    /// `x |> f(args)` is `f(x, args)`; `x |> f` is `f(x)`. Semantic
    /// analysis checked them as those calls, under the ids used here.
    mutating func lowerPipe(_ expr: Expr, _ left: Expr, _ right: Expr) {
        let piped = Argument(range: left.range, label: nil, value: left)
        if case .call(let callee, let args) = right.kind {
            let call = Expr(id: right.id, range: expr.range, kind: .call(callee, args: [piped] + args))
            lowerCall(call, callee: callee, args: [piped] + args)
        } else {
            let call = Expr(id: expr.id, range: expr.range, kind: .call(right, args: [piped]))
            lowerCall(call, callee: right, args: [piped])
        }
    }

    // MARK: Function values and lambdas

    /// A named function as a value: a closure with an empty environment
    /// whose code drops it and enters the function.
    mutating func lowerFunctionValue(_ id: SymbolID, debug range: SourceRange?) {
        let captured = liftedCaptures(id)
        if !captured.isEmpty {
            // The environment holds the captured values; the code unpacks
            // them into the parameters that the lifted function takes.
            for symbol in captured {
                if let local = local(symbol) { load(local, debug: range) } else { builder.emit(.push(ref(symbol)), debug: range) }
            }
            builder.emit(.push(.nil), debug: range)
            buildPairs(captured.count + 1, debug: range)
            let saved = builder.state
            let n = captured.count
            builder.begin(depth: fnParams(id).count + 2)
            let entry = builder.emit(.part(n), debug: range)  // the first value on top, nil below the last
            builder.emit(.roll(n + 1), debug: range)
            builder.emit(.drop(1), debug: range)
            builder.emit(.roll(n + 1), debug: range)  // the return address on top again
            builder.link(to: ref(id))
            builder.restore(saved)
            builder.emit(.push(.instr(entry)), debug: range)
            builder.emit(.pair(1), debug: range)
            return
        }
        let name = "\(names[id] ?? model[id].name).closure"
        if builder.module.definition(named: name) == nil {
            let saved = builder.state
            builder.begin(depth: fnParams(id).count + 2)
            let entry = builder.emit(.drop(1), debug: range)
            builder.link(to: ref(id))
            builder.define(name, .pair(.instr(entry), .nil))
            builder.restore(saved)
        }
        builder.emit(.push(.ref(IRRef(name: name))), debug: range)
    }

    mutating func lowerLambda(_ expr: Expr, params: [Param], body: FnBody) {
        let range = expr.range
        let captured = model.captures[expr.id] ?? []
        // The environment: the captured values, as a list.
        for id in captured {
            if let local = local(id) { load(local, debug: range) } else { builder.emit(.push(ref(id)), debug: range) }
        }
        builder.emit(.push(.nil), debug: range)
        if !captured.isEmpty { buildPairs(captured.count + 1, debug: range) }
        // The code: arguments, return address, environment.
        let saved = (scopes, frame, receiver, builder.state)
        let savedSelf = (selfSlot, assignedState)
        (selfSlot, assignedState) = (nil, nil)
        scopes = [[:]]
        receiver = nil
        frame = Frame(kind: .function(arguments: params.count))
        for (index, param) in params.enumerated() {
            if let symbol = model.declared[param.id] { bind(symbol, .stack(index)) }
        }
        builder.begin(depth: params.count + 2)
        let entry = InstrID(builder.module.instructions.count)
        if captured.isEmpty {
            builder.emit(.drop(1), debug: range)
        } else {
            builder.emit(.part(captured.count), debug: range)
            // The captured values are on top, the first on top; the tail
            // `nil` stays below them.
            for (offset, id) in captured.enumerated() {
                bind(id, .stack(params.count + 1 + captured.count - offset))
            }
        }
        lowerFunctionBody(body)
        (scopes, frame, receiver) = (saved.0, saved.1, saved.2)
        (selfSlot, assignedState) = savedSelf
        builder.restore(saved.3)
        builder.emit(.push(.instr(entry)), debug: range)
        builder.emit(.pair(1), debug: range)
    }
}
