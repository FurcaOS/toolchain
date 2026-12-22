import FurcaSema
import FurcaSyntax

/// Behaviors, dispatch, effects and entry points (grammar §4.5, §7).
///
/// The state of a behavior is the pair-list of its state parameters and
/// fields. A behavior value is the pair `code,state`, which `create` and
/// `become` take apart. A selector message is `selector,customer,request`
/// when the handler declares a reply type and `selector,request`
/// otherwise; the request is `nil`, the one argument, or the tuple of the
/// arguments.
extension Lowering {
    // MARK: Tags

    /// The tag block of a protocol or of an actor's own handlers.
    func tagBlockName(_ owner: SymbolID) -> String {
        "\(names[owner] ?? model[owner].name)#tags"
    }

    /// The members of a protocol, or the own selector handlers of an
    /// actor, that take tags, in order.
    func taggedMembers(_ owner: SymbolID) -> [SymbolID] {
        (model.memberOrder[owner] ?? []).filter { id in
            switch model[id].kind {
            case .event: return true
            case .handler:
                if case .handler(let h) = model[id].decl, case .selector = h.head { return true }
                return false
            default: return false
            }
        }
    }

    /// The tag of a protocol member, or the first tag that an actor's
    /// selector handler answers.
    func tagValue(_ member: SymbolID) -> IRValue {
        guard let owner = model[member].parent else { return .undef }
        if model[owner].kind == .actorType || model[owner].kind == .mixin {
            let tags = handlerTags(of: owner)[member] ?? []
            return tags.first.map { .tag($0) } ?? .undef
        }
        let position = taggedMembers(owner).firstIndex(of: member) ?? 0
        return .tag(TagRef(module: originKey(owner), block: tagBlockName(owner), position: position))
    }

    /// The protocols and actors in the type of `actor`, transitively.
    func supertypes(of actor: SymbolID) -> [SymbolID] {
        var result: [SymbolID] = []
        var queue = [actor]
        let types = TypeSystem(model: model, file: file)
        while let next = queue.first {
            queue.removeFirst()
            for case .nominal(let id, _) in types.declaredSupertypes(of: next) where !result.contains(id) {
                result.append(id)
                queue.append(id)
            }
        }
        return result
    }

    /// The tags that each selector handler of an actor answers: those of
    /// the members of its protocols that have its name and number of
    /// parameters (rule 27), and otherwise a position in the actor's own
    /// block.
    func handlerTags(of actor: SymbolID) -> [SymbolID: [TagRef]] {
        let handlers = ownHandlers(of: actor).filter { id in
            if case .handler(let h) = model[id].decl, case .selector = h.head { return true }
            return false
        }
        var result: [SymbolID: [TagRef]] = [:]
        for supertype in supertypes(of: actor) {
            switch model[supertype].kind {
            case .protocolType:
                for (position, member) in taggedMembers(supertype).enumerated() {
                    guard let handler = handlers.first(where: { implements($0, member) }) else { continue }
                    result[handler, default: []].append(TagRef(module: originKey(supertype), block: tagBlockName(supertype), position: position))
                }
            case .actorType:
                for (position, member) in ownTagged(supertype).enumerated() {
                    guard let handler = handlers.first(where: { implements($0, member) }) else { continue }
                    result[handler, default: []].append(TagRef(module: originKey(supertype), block: tagBlockName(supertype), position: position))
                }
            default:
                break
            }
        }
        for (position, handler) in ownTagged(actor).enumerated() {
            result[handler, default: []].append(TagRef(module: originKey(actor), block: tagBlockName(actor), position: position))
        }
        return result
    }

    /// The selector handlers of an actor that none of its protocols
    /// declares: they form the actor's own protocol.
    func ownTagged(_ actor: SymbolID) -> [SymbolID] {
        let protocols = supertypes(of: actor).filter { model[$0].kind == .protocolType }
        return taggedMembers(actor).filter { handler in
            !protocols.contains { p in taggedMembers(p).contains { implements(handler, $0) } }
        }
    }

    func implements(_ handler: SymbolID, _ member: SymbolID) -> Bool {
        guard model[handler].name == model[member].name else { return false }
        return selectorParams(handler).count == selectorParams(member).count
    }

    func selectorParams(_ handler: SymbolID) -> [Param] {
        if case .handler(let h) = model[handler].decl, case .selector(_, let params, _) = h.head { return params }
        return []
    }

    func hasReply(_ handler: SymbolID) -> Bool {
        if case .handler(let h) = model[handler].decl, case .selector(_, _, let reply) = h.head { return reply != nil }
        return false
    }

    /// The handlers of an actor, then those of its mixins.
    func ownHandlers(of actor: SymbolID) -> [SymbolID] {
        var result = (model.memberOrder[actor] ?? []).filter { model[$0].kind == .handler }
        let types = TypeSystem(model: model, file: file)
        for case .nominal(let mixin, _) in types.declaredSupertypes(of: actor) where model[mixin].kind == .mixin {
            result += (model.memberOrder[mixin] ?? []).filter { model[$0].kind == .handler }
        }
        return result
    }

    /// Declares the tag blocks of the protocols and actors of the module.
    mutating func declareTagBlocks(_ module: Module) {
        for item in module.items {
            guard let id = model.declared[item.decl.id] else { continue }
            switch item.decl.kind {
            case .protocol(let p):
                let base = p.tagBase.map { Int($0.magnitude) * ($0.negative ? -1 : 1) }
                builder.module.tagBlocks.append(TagBlock(name: tagBlockName(id),
                                                         members: taggedMembers(id).map { model[$0].name },
                                                         fixedBase: base))
            case .actor:
                let own = ownTagged(id)
                if !own.isEmpty {
                    builder.module.tagBlocks.append(TagBlock(name: tagBlockName(id), members: own.map { model[$0].name }))
                }
            default:
                break
            }
        }
    }

    // MARK: State

    /// The state parameters and fields of an actor, in the order of its
    /// state list.
    func stateSymbols(_ actor: SymbolID) -> [SymbolID] {
        let members = model.memberOrder[actor] ?? []
        var result = members.filter { model[$0].kind == .stateParam }
        result += members.filter { model[$0].kind == .actorField }
        let types = TypeSystem(model: model, file: file)
        for case .nominal(let mixin, _) in types.declaredSupertypes(of: actor) where model[mixin].kind == .mixin {
            result += (model.memberOrder[mixin] ?? []).filter { model[$0].kind == .actorField }
        }
        return result
    }

    /// With the state arguments of `actor` on the stack, computes its
    /// fields and leaves the behavior value `code,state`.
    mutating func lowerBehaviorValue(_ actor: SymbolID, arguments: Int, debug range: SourceRange?) {
        let state = stateSymbols(actor)
        let base = builder.depth - arguments
        pushScope()
        for (index, id) in state.prefix(arguments).enumerated() { bind(id, .stack(base + index)) }
        for id in state.dropFirst(arguments) {
            if case .field(let field) = model[id].decl { lowerExpr(field.value) } else { builder.emit(.push(.undef)) }
            bind(id, .stack(builder.depth - 1))
        }
        popScope()
        builder.emit(.push(.nil), debug: range)
        buildPairs(state.count + 1, debug: range)
        builder.emit(.push(ref(actor)), debug: range)
        builder.emit(.pair(1), debug: range)
    }

    // MARK: Behaviors

    mutating func lowerBehavior(_ actor: ActorDecl, id: SymbolID, range: SourceRange) {
        let saved = (scopes, frame, receiver, builder.state)
        builder.begin()
        let entry = InstrID(builder.module.instructions.count)
        builder.define(names[id]!, .instr(entry), debug: range)
        scopes = [[:]]
        receiver = nil
        frame = Frame(kind: .entry)
        let state = stateSymbols(id)
        for (index, symbol) in state.enumerated() { bind(symbol, .state(index + 1)) }
        let tags = handlerTags(of: id)
        for h in handlerDecls(actor, id: id) {
            let symbol = model.declared[h.id]
            lowerHandler(h, symbol: symbol, tags: symbol.flatMap { tags[$0] } ?? [], actor: id, state: state)
            guard builder.isReachable else { break }
        }
        if builder.isReachable { lowerAbort(kind: "no_handler", debug: range) }
        for method in actor.body.members {
            if case .method(let fn) = method { queueFunction(fn) }
        }
        (scopes, frame, receiver) = (saved.0, saved.1, saved.2)
        builder.restore(saved.3)
    }

    /// Tests whether the message is for `handler`; on a match runs it,
    /// otherwise continues with the next handler.
    /// The handlers of an actor in the order of dispatch: its own, then
    /// those of its mixins in the order of `with` (§4.5).
    func handlerDecls(_ actor: ActorDecl, id: SymbolID) -> [Handler] {
        var result: [Handler] = actor.body.members.compactMap { if case .handler(let h) = $0 { h } else { nil } }
        let types = TypeSystem(model: model, file: file)
        for case .nominal(let mixin, _) in types.declaredSupertypes(of: id) where model[mixin].kind == .mixin {
            guard case .decl(let decl) = model[mixin].decl, case .mixin(let m) = decl.kind else { continue }
            result += m.body.members.compactMap { if case .handler(let h) = $0 { h } else { nil } }
        }
        return result
    }

    private mutating func lowerHandler(_ handler: Handler, symbol: SymbolID?, tags: [TagRef], actor: SymbolID,
                                       state: [SymbolID]) {
        let range = handler.range
        var fails: [Flow] = []
        pushScope()
        switch handler.head {
        case .selector(_, let params, let replyType):
            // The selector is one of the handler's tags.
            var matched: [Flow] = []
            for tag in tags {
                builder.emit(.msg(1), debug: range)
                builder.emit(.eq(.tag(tag)), debug: range)
                let (yes, no) = builder.emitIf(debug: range)
                matched.append(yes)
                builder.resume(no)
            }
            fails.append(builder.flow)
            builder.merge(matched)
            let reply: Int? = replyType == nil ? nil : builder.depth
            if replyType != nil { builder.emit(.msg(2), debug: range) }
            let request = replyType == nil ? -1 : -2
            for (index, param) in params.enumerated() {
                builder.emit(.msg(request), debug: param.range)
                if params.count > 1 {
                    builder.emit(index < params.count - 1 ? .nth(index + 1) : .nth(-index), debug: param.range)
                }
                if let id = model.declared[param.id] {
                    checkParameterType(model.symbolTypes[id] ?? .any, debug: param.range)
                    bind(id, .stack(builder.depth - 1))
                }
            }
            frame.kind = .handler(reply: reply)
        case .pattern(let pattern):
            builder.emit(.msg(0), debug: range)
            fails += matchPattern(pattern, subject: 0, unwrap: false, cleanupTo: 0, debug: range)
            frame.kind = .handler(reply: nil)
        case .event:
            fails.append(builder.flow)
            builder.merge([])
        }
        if let guardExpr = handler.guardExpr, builder.isReachable {
            lowerExpr(guardExpr)
            var matcher = PatternMatcher(cleanupTo: 0)
            matcher.test(&self, debug: guardExpr.range)
            fails += matcher.fails
        }
        if builder.isReachable, let body = handler.body {
            if body.containsAwait {
                builder.emit(.actor(.self), debug: range)
                selfSlot = .stack(builder.depth - 1)
            }
            loadFieldsIfAssigned(body, state: state)
            lowerBlock(body, value: true)
            if builder.isReachable { lowerCommit(debug: range) }
        }
        popScope()
        frame.kind = .entry
        assignedState = nil
        selfSlot = nil
        builder.merge(fails)
    }

    /// `#type_check`: a typed parameter of a handler holds a value of its
    /// type, or the transaction aborts (grammar §7).
    mutating func checkParameterType(_ type: FType, debug range: SourceRange) {
        guard !isTrivialTest(type) else { return }
        builder.emit(.dup(1), debug: range)
        lowerTypeTest(type, debug: range)
        let (pass, fail) = builder.emitIf(debug: range)
        builder.resume(fail)
        lowerAbort(kind: "type_check", debug: range)
        builder.resume(pass)
    }

    /// A handler that assigns fields works on copies of them on the stack,
    /// from which `commit` builds the new state. A handler that awaits
    /// reads them from copies too, which the continuation actor keeps.
    private mutating func loadFieldsIfAssigned(_ body: Block, state: [SymbolID]) {
        let assigns = assignsFields(body, state: Set(state))
        guard !state.isEmpty, assigns || body.containsAwait else { return }
        builder.emit(.state(0), debug: body.range)
        builder.emit(.part(state.count), debug: body.range)
        // `nil`, then the last field … the first on top.
        let top = builder.depth - 1
        for (index, id) in state.enumerated() { bind(id, .stack(top - index)) }
        if assigns { assignedState = state }
    }

    private func assignsFields(_ block: Block, state: Set<SymbolID>) -> Bool {
        func statements(_ block: Block) -> Bool { block.statements.contains(where: statement) }
        func statement(_ s: Stmt) -> Bool {
            switch s.kind {
            case .assign:
                return model.references[s.id]?.first.map { state.contains($0) } ?? false
            case .while(_, let b), .for(_, _, let b): return statements(b)
            case .expr(let e), .let(_, _, let e), .var(_, _, let e): return expr(e)
            default: return false
            }
        }
        func expr(_ e: Expr) -> Bool {
            switch e.kind {
            case .block(let b): return statements(b)
            case .if(_, let then, let other): return statements(then) || (other.map(expr) ?? false)
            case .match(_, let arms): return arms.contains { expr($0.body) }
            default: return false
            }
        }
        return statements(block)
    }

    /// Ends a handler: sends the value on top to the customer when the
    /// handler replies, stores assigned fields with `become`, and commits.
    mutating func lowerCommit(debug range: SourceRange) {
        if case .handler(let reply?) = frame.kind {
            load(.stack(reply), debug: range)
            builder.emit(.actor(.send), debug: range)
        } else {
            builder.emit(.drop(1), debug: range)
        }
        lowerStoreFields(debug: range)
        builder.emit(.end(.commit), debug: range)
    }

    /// Assignments to fields outside a handler that copies them.
    mutating func storeField(_ index: Int, debug range: SourceRange) {
        builder.emit(.drop(1), debug: range)
    }

    // MARK: Effects

    mutating func lowerSend(message: Expr, to: Expr?, via: Expr?, debug range: SourceRange) {
        if let to {
            lowerExpr(message)
            lowerExpr(to)
        } else if case .call(let callee, let args) = message.kind {
            lowerSelectorMessage(message, callee: callee, args: args, target: true)
        } else {
            return
        }
        if let via {
            lowerExpr(via)
            builder.emit(.actor(.post), debug: range)
        } else {
            builder.emit(.actor(.send), debug: range)
        }
    }

    /// Pushes the selector message `target.name(args)`, and the target
    /// after it when `target` is set.
    mutating func lowerSelectorMessage(_ expr: Expr, callee: Expr, args: [Argument], target: Bool = false) {
        let range = expr.range
        guard case .member(let receiver, _) = callee.kind, let handler = model.targets[expr.id] else {
            builder.emit(.push(.undef), debug: range)
            if target { builder.emit(.push(.undef), debug: range) }
            return
        }
        let params = selectorParams(handler)
        builder.emit(.push(tagValue(handler)), debug: range)
        if hasReply(handler) { builder.emit(.push(.undef), debug: range) }  // no customer
        lowerArguments(expr, args: args, params: params)
        let count = model.argumentOrder[expr.id]?.count ?? args.count
        switch count {
        case 0: builder.emit(.push(.nil), debug: range)
        case 1: break
        default: buildPairs(count, debug: range)
        }
        buildPairs(hasReply(handler) ? 3 : 2, debug: range)
        if target { lowerExpr(receiver) }
    }

    mutating func lowerBecome(_ behavior: Expr, debug range: SourceRange) {
        lowerExpr(behavior)
        builder.emit(.part(1), debug: range)
        builder.emit(.actor(.become), debug: range)
        // The new behavior replaces the state that `commit` would store.
        assignedState = nil
    }

    // MARK: Entry points

    /// `boot` and `test`: behaviors that receive the capabilities of the
    /// program as a `Dict<Fixnum, Actor>` (grammar §4.6).
    mutating func lowerEntryPoint(name: String, parameter: Pattern?, body: Block, range: SourceRange) {
        let saved = (scopes, frame, receiver, builder.state)
        builder.begin()
        let entry = InstrID(builder.module.instructions.count)
        builder.define(name, .instr(entry), debug: range)
        scopes = [[:]]
        receiver = nil
        frame = Frame(kind: .entry)
        builder.emit(.msg(0), debug: parameter?.range ?? range)
        if let parameter { bindPattern(parameter, debug: parameter.range) }
        if body.containsAwait {
            builder.emit(.actor(.self), debug: range)
            selfSlot = .stack(builder.depth - 1)
        }
        lowerBlock(body, value: true)
        if builder.isReachable { lowerCommit(debug: range) }
        selfSlot = nil
        (scopes, frame, receiver) = (saved.0, saved.1, saved.2)
        builder.restore(saved.3)
    }
}
