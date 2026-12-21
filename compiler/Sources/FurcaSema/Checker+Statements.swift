import FurcaSyntax

/// What a condition tells about local names (§4.10).
struct Narrowing {
    var whenTrue: [SymbolID: FType] = [:]
    var whenFalse: [SymbolID: FType] = [:]
}

extension Checker {
    /// Checks `expr` against `expected` and gives `.error` when it does not
    /// fit, so that the enclosing expression does not report it again.
    mutating func checkHinted(_ expr: Expr, expected: FType?) -> FType {
        let type = checkExpr(expr, expected: expected)
        if let expected, !types.isSubtype(type, expected) { return .error }
        return type
    }

    /// The value of a block: that of its last statement if it is an
    /// expression, `undef` otherwise, and `never` when it does not complete.
    mutating func checkBlock(_ block: Block, expected: FType?) -> FType {
        let saved = context.narrowed
        var value: FType = .undef
        for (index, statement) in block.statements.enumerated() {
            let isLast = index == block.statements.count - 1
            let type = checkStatement(statement, expected: isLast ? expected : nil)
            value = isLast || type == .never ? type : .undef
            if type == .never && !isLast { break }
        }
        context.narrowed = saved
        return value
    }

    /// Checks a statement; returns the value of an expression statement,
    /// `never` for one that does not complete, and `undef` otherwise.
    mutating func checkStatement(_ statement: Stmt, expected: FType?) -> FType {
        switch statement.kind {
        case .let(let pattern, let typeExpr, let value):
            let declared = typeExpr.map { type(of: $0) }
            let valueType = checkHinted(value, expected: declared)
            checkPattern(pattern, against: declared ?? valueType)
            return .undef
        case .var(let name, let typeExpr, let value):
            let declared = typeExpr.map { type(of: $0) }
            let valueType = checkHinted(value, expected: declared)
            var type = declared ?? valueType
            if declared == nil, [.undef, .list(.never), .dict(.never, .never)].contains(valueType) {
                error("the type of '\(name.name)' does not follow from its initial value; write it", at: name.range)
                type = .error
            }
            if let id = model.declared[statement.id] { model.symbolTypes[id] = type }
            return .undef
        case .assign(let target, let op, let value):
            checkAssignment(statement, target: target, op: op, value: value)
            return .undef
        case .expr(let expr):
            return checkHinted(expr, expected: expected)
        case .return(let value):
            checkReturn(value, at: statement.range)
            return .never
        case .break, .continue:
            if context.loopDepth == 0 {
                let word = statement.kind == .break ? "break" : "continue"
                error("'\(word)' is used only in a 'while' or 'for' loop", at: statement.range)
            }
            return .never
        case .send(let message, let to, let via):
            checkSend(statement, message: message, to: to, via: via)
            return .undef
        case .emit(_, let args):
            for arg in args { checkExpr(arg.value, expected: nil) }
            return .undef
        case .become(let behavior):
            checkBecome(behavior, at: statement.range)
            return .undef
        case .abort(let reason):
            if let reason { checkExpr(reason, expected: nil) }
            return .never
        case .assert(let condition):
            checkExpr(condition, expected: nil)
            return .undef
        case .while(let condition, let body):
            let saved = context.narrowed
            // An `await` in the loop runs the next iteration, the condition
            // included, in its continuation (rule 4).
            if condition.containsAwait || body.containsAwait { context.awaited = true }
            let narrowing = checkCondition(condition)
            for (symbol, type) in narrowing.whenTrue { context.narrowed[symbol] = type }
            context.loopDepth += 1
            _ = checkBlock(body, expected: nil)
            context.loopDepth -= 1
            context.narrowed = saved
            return .undef
        case .for(let pattern, let sequence, let body):
            let sequenceType = checkExpr(sequence, expected: nil)
            let element: FType
            switch sequenceType {
            case .list(let e): element = e == .never ? .error : e
            case .dict(let k, let v): element = .tuple([k, v])
            case .error: element = .error
            case .any:
                _ = require(.any, fits: .list(.any), at: sequence.range)
                element = .error
            default:
                error("a 'for' loop goes over a list or a dict, not a value of type '\(describe(sequenceType))'",
                      at: sequence.range)
                element = .error
            }
            checkPattern(pattern, against: element)
            if body.containsAwait { context.awaited = true }
            context.loopDepth += 1
            _ = checkBlock(body, expected: nil)
            context.loopDepth -= 1
            return .undef
        case .fn(let fn):
            if let id = model.declared[statement.id] {
                checkTypeParams(fn.typeParams)
                checkFunction(fn, id: id)
            }
            return .undef
        }
    }

    // MARK: Conditions

    mutating func checkCondition(_ condition: Condition) -> Narrowing {
        switch condition {
        case .let(let pattern, let value):
            let valueType = checkExpr(value, expected: nil)
            // `if let y = x` with `x: T?` matches only a `T` (§4.10).
            if case .optional(let inner) = valueType, isIrrefutable(pattern) {
                model.unwrappingPatterns.insert(pattern.id)
                checkPattern(pattern, against: inner)
            } else {
                checkPattern(pattern, against: valueType)
            }
            return Narrowing()
        case .expr(let expr):
            checkExpr(expr, expected: .bool)
            return narrowing(of: expr)
        }
    }

    /// Whether `pattern` matches every value: a name or `_`.
    func isIrrefutable(_ pattern: Pattern) -> Bool {
        switch pattern.kind {
        case .wildcard, .binding: return true
        case .as(let inner, _): return isIrrefutable(inner)
        default: return false
        }
    }

    /// `x != undef`, `x == undef` and `x is T` narrow a local name or a
    /// parameter `x` (§4.10).
    private func narrowing(of expr: Expr) -> Narrowing {
        var result = Narrowing()
        switch expr.kind {
        case .paren(let inner):
            return narrowing(of: inner)
        case .binary(let op, let left, let right) where op == .equal || op == .notEqual:
            var subject = left
            if case .literal(.undef) = left.kind { subject = right }
            else if case .literal(.undef) = right.kind {} else { return result }
            guard let (id, type) = localName(subject), case .optional(let inner) = type else { return result }
            if op == .notEqual { result.whenTrue[id] = inner } else { result.whenFalse[id] = inner }
        case .is(let value, let typeExpr):
            guard let (id, _) = localName(value) else { return result }
            result.whenTrue[id] = types.type(of: typeExpr, report: nil)
        case .binary(.and, let left, let right):
            let a = narrowing(of: left)
            let b = narrowing(of: right)
            result.whenTrue = a.whenTrue.merging(b.whenTrue) { _, new in new }
        default:
            break
        }
        return result
    }

    func localName(_ expr: Expr) -> (SymbolID, FType)? {
        guard case .name = expr.kind, let id = model.references[expr.id]?.first, model.references[expr.id]?.count == 1
        else { return nil }
        switch model[id].kind {
        case .local, .parameter: return (id, context.narrowed[id] ?? model.symbolTypes[id] ?? .error)
        default: return nil
        }
    }

    // MARK: Assignments and returns

    private mutating func checkAssignment(_ statement: Stmt, target: Ident, op: Operator, value: Expr) {
        guard let id = model.references[statement.id]?.first else {
            checkExpr(value, expected: nil)
            return
        }
        let symbol = model[id]
        var targetType = symbolType(id)
        switch symbol.kind {
        case .local where symbol.isMutable:
            break
        case .actorField, .stateParam:
            if !symbol.isMutable {
                error("'\(target.name)' is not a 'var' field; only 'var' fields are assigned (rule 7)", at: target.range)
                targetType = .error
            } else if !isOwnField(symbol) {
                error("only the 'var' fields of the current actor are assigned (rule 7)", at: target.range)
                targetType = .error
            } else {
                requireEffects("an assignment to a field", at: statement.range)
                if context.awaited {
                    error("after an 'await', fields are read-only copies; '\(target.name)' cannot be assigned (rule 4)",
                          at: target.range)
                }
            }
        default:
            error("'\(target.name)' is not a 'var' variable; only 'var' variables and fields are assigned (rule 7)",
                  at: target.range)
            targetType = .error
        }
        if let closure = context.closure, model.captures[closure]?.contains(id) == true,
           symbol.kind == .local || symbol.kind == .parameter {
            error("the closure copies '\(target.name)' when it is created, so it cannot assign it (rule 7)",
                  at: target.range)
        }
        context.narrowed.removeValue(forKey: id)
        if op == .assign {
            checkExpr(value, expected: targetType)
        } else {
            if targetType != .error { require(targetType, fits: .fixnum, at: target.range) }
            checkExpr(value, expected: .fixnum)
        }
    }

    /// Whether `symbol` is a field of the current actor or of a mixin it
    /// includes.
    func isOwnField(_ symbol: Symbol) -> Bool {
        guard let actor = context.actor, let parent = symbol.parent else { return false }
        if parent == actor { return true }
        return types.declaredSupertypes(of: actor).contains { if case .nominal(parent, _) = $0 { true } else { false } }
    }

    /// Grammar §6 rule 5.
    private mutating func checkReturn(_ value: Expr?, at range: SourceRange) {
        guard context.returnsValue else {
            if let value {
                checkExpr(value, expected: nil)
                let place = context.kind == .boot ? "'boot'" : context.kind == .test ? "a test"
                    : "a handler without a reply type"
                error("'return' in \(place) takes no value (rule 5)", at: value.range)
            }
            return
        }
        guard let value else {
            if let declared = context.returnType, !types.isSubtype(.undef, declared) {
                error("'return' needs a value of type '\(describe(declared))'", at: range)
            }
            context.returns.append(.undef)
            return
        }
        let type = checkHinted(value, expected: context.returnType)
        context.returns.append(type)
    }

    // MARK: Actor statements

    private mutating func checkSend(_ statement: Stmt, message: Expr, to: Expr?, via: Expr?) {
        requireEffects("'send'", at: statement.range)
        if to == nil {
            if case .call(let callee, _) = message.kind, case .member = callee.kind {
                pendingSelectorMessage = message.id
            } else {
                error("'send' without 'to' sends a selector message such as 'cell.read()' (rule 6)", at: message.range)
            }
            let type = checkExpr(message, expected: nil)
            if type != .error, !model.selectorMessages.contains(message.id), pendingSelectorMessage == message.id {
                error("'send' without 'to' sends a selector message to an actor (rule 6)", at: message.range)
            }
            pendingSelectorMessage = nil
        } else {
            checkExpr(message, expected: nil)
        }
        if let to { checkExpr(to, expected: .actor) }
        if let via { checkExpr(via, expected: .sponsor) }
    }

    private mutating func checkBecome(_ behavior: Expr, at range: SourceRange) {
        requireEffects("'become'", at: range)
        if context.awaited {
            error("'become' is not allowed after an 'await': the rest of the handler runs in a continuation actor (rule 4)",
                  at: range)
        }
        let type = checkExpr(behavior, expected: nil)
        guard let actor = context.actor else {
            if context.effectsAllowed { error("'become' is used only in an actor", at: range) }
            return
        }
        switch type {
        case .behavior(let target):
            if !behaviorKeepsType(target, of: actor) {
                error("'\(describe(target))' is not a subtype of '\(model[actor].name)', so 'become' would break the type of the actor (rule 25)",
                      at: behavior.range)
            }
        case .error:
            break
        default:
            error("'become' takes a behavior value, such as 'Counter(5)', not a value of type '\(describe(type))'",
                  at: behavior.range)
        }
    }

    /// Rule 25: the new behavior is a subtype of every protocol in the type
    /// of the current actor, the protocol of its own handlers included.
    func behaviorKeepsType(_ target: FType, of actor: SymbolID) -> Bool {
        let current = FType.nominal(actor, types.typeParams(of: actor).map { .typeParam($0) })
        if target == .actor { return !hasOwnSelectorHandlers(actor) && types.declaredSupertypes(of: actor).isEmpty }
        if types.isSubtype(target, current) { return true }
        if hasOwnSelectorHandlers(actor) { return false }
        return types.declaredSupertypes(of: actor).allSatisfy { types.isSubtype(target, $0) }
    }

    /// Whether an actor has selector handlers that none of its protocols
    /// declares, which form a protocol of its own (§4.5).
    func hasOwnSelectorHandlers(_ actor: SymbolID) -> Bool {
        let own = (model.memberOrder[actor] ?? []).filter { model[$0].kind == .handler }
        return own.contains { handler in
            !types.declaredSupertypes(of: actor).contains { supertype in
                guard case .nominal(let p, _) = supertype else { return false }
                return model.members(of: p, named: model[handler].name).contains { model[$0].kind == .handler }
                    || tagMember(of: p, named: model[handler].name) != nil
            }
        }
    }

    // MARK: Handlers and entry points

    mutating func checkHandler(_ handler: Handler, actor: SymbolID?, protocolMember: Bool) {
        let saved = context
        context = Context(kind: .handler(reply: nil), actor: actor)
        if protocolMember { context.kind = .actorFunction }
        switch handler.head {
        case .selector(_, let params, let returnType):
            for param in params { _ = declaredType(of: param, what: "parameter") }
            let reply = returnType.map { type(of: $0) }
            if !protocolMember { context.kind = .handler(reply: reply) }
            context.returnType = reply
            context.returnsValue = reply != nil
        case .event(_, _, let params):
            for param in params { _ = declaredType(of: param, what: "parameter") }
        case .pattern(let pattern):
            // The message of a pattern handler is an `Any` (§4.5).
            checkPattern(pattern, against: .any)
        }
        if let guardExpr = handler.guardExpr { checkExpr(guardExpr, expected: nil) }
        if let body = handler.body {
            let value = checkBlock(body, expected: context.returnType)
            if let reply = context.returnType, !types.isSubtype(value, reply) {
                error("the handler ends without a reply of type '\(describe(reply))'", at: handler.range)
            }
        }
        context = saved
    }

    mutating func checkEntryPoint(_ decl: Decl) {
        let saved = context
        switch decl.kind {
        case .boot(let boot):
            context = Context(kind: .boot)
            // The message of `boot` is the dict of device capabilities (§4.6).
            checkPattern(boot.parameter, against: .dict(.fixnum, .actor))
            _ = checkBlock(boot.body, expected: nil)
        case .test(let test):
            context = Context(kind: .test)
            if let parameter = test.parameter { checkPattern(parameter, against: .dict(.fixnum, .actor)) }
            _ = checkBlock(test.body, expected: nil)
        default:
            break
        }
        context = saved
    }
}
