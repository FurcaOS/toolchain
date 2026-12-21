import FurcaSema
import FurcaSyntax

/// `await` (grammar §4.7, §7): `actor create` of a continuation actor `k`
/// whose behavior is the rest of the handler.
///
/// The state of `k` is a copy of the whole stack at the `await`: the
/// locals, the customer of the handler, the copies of the fields and
/// `self` that a handler with an `await` keeps on its stack, and the
/// temporaries of an expression in progress. The code of `k` is the next
/// instruction of the handler: it restores the stack from the state,
/// pushes the reply and goes on. So the instructions after an `await`
/// run in `k`, and the same instructions serve both actors where the
/// paths of the handler join, such as after an `if` that awaits in one
/// branch only. The stack has the same layout in both, and nothing reads
/// the state of the actor directly once the handler awaits.
extension Lowering {
    mutating func lowerAwait(_ expr: Expr, operand: Expr, failure: AwaitElse?) {
        let range = expr.range
        guard let kind = model.awaits[expr.id], case .call(let callee, let args) = operand.kind else {
            builder.emit(.push(.undef), debug: range)
            return
        }
        // The state of `k`: the stack, as `part` gives it back.
        let depth = builder.depth
        if depth == 0 {
            builder.emit(.push(.nil), debug: range)
        } else {
            builder.emit(.dup(depth), debug: range)
            if depth > 1 { builder.emit(.pair(depth - 1), debug: range) }
        }
        let code = builder.emit(.push(.undef), debug: range)  // the entry of the continuation
        builder.emit(.actor(.create), debug: range)
        let k = Local.stack(depth)

        switch kind {
        case .service:
            load(k, debug: range)
            if !args.isEmpty {
                lowerRequest(args, debug: operand.range)
                buildPairs(2, debug: range)  // k,args
            }
            lowerExpr(callee)
        case .requestor:
            builder.emit(.push(.undef), debug: range)  // to_cancel
            load(k, debug: range)
            if args.isEmpty { builder.emit(.push(.undef), debug: range) } else { lowerRequest(args, debug: operand.range) }
            buildPairs(3, debug: range)
            lowerExpr(callee)
        case .selector(let handler, _):
            guard case .member(let receiver, _) = callee.kind else { return }
            builder.emit(.push(tagValue(handler)), debug: range)
            load(k, debug: range)
            lowerArguments(operand, args: args, params: selectorParams(handler))
            let count = model.argumentOrder[operand.id]?.count ?? args.count
            switch count {
            case 0: builder.emit(.push(.nil), debug: range)
            case 1: break
            default: buildPairs(count, debug: range)
            }
            buildPairs(3, debug: range)
            lowerExpr(receiver)
        }
        builder.emit(.actor(.send), debug: range)
        // The transaction commits at the `await`.
        lowerStoreFields(debug: range)
        builder.emit(.end(.commit), debug: range)

        // The continuation.
        builder.beginReturn(depth: 0, returnAddresses: [code])
        if depth > 0 { builder.emit(.state(0), debug: range) }
        if depth > 1 { builder.emit(.part(depth - 1), debug: range) }
        switch kind {
        case .service, .selector:
            builder.emit(.msg(0), debug: range)
            checkParameterType(kind.reply, debug: range)
        case .requestor:
            builder.emit(.msg(1), debug: range)
            let (success, failed) = builder.emitIf(debug: range)
            builder.resume(failed)
            builder.emit(.msg(-1), debug: range)  // the error
            if let failure {
                pushScope()
                if let symbol = model.declared[expr.id] { bind(symbol, .stack(builder.depth - 1)) }
                lowerBlock(failure.block, value: false)
                popScope()
                if builder.isReachable { lowerAbort(kind: "await", debug: failure.block.range) }
            } else {
                builder.emit(.end(.abort), debug: range)
            }
            builder.resume(success)
            builder.emit(.msg(-1), debug: range)  // the output
            checkParameterType(kind.reply, debug: range)
        }
    }

    /// Pushes the input of a requestor or service: the one argument, or
    /// the tuple of them.
    private mutating func lowerRequest(_ args: [Argument], debug range: SourceRange) {
        for arg in args { lowerExpr(arg.value) }
        if args.count > 1 { buildPairs(args.count, debug: range) }
    }

    /// Stores the fields that the handler assigned with `become`. In a
    /// handler that awaits, the same instructions may run in the
    /// continuation actor, which must keep its behavior: they store only
    /// when `self` is the actor of the handler.
    mutating func lowerStoreFields(debug range: SourceRange) {
        guard let state = assignedState, let actor = state.first.flatMap({ model[$0].parent }) else { return }
        var skip: Flow? = nil
        if let selfSlot {
            builder.emit(.actor(.self), debug: range)
            load(selfSlot, debug: range)
            builder.emit(.cmp(.eq), debug: range)
            let (store, other) = builder.emitIf(debug: range)
            builder.resume(store)
            skip = other
        }
        for id in state {
            if let local = local(id) { load(local, debug: range) }
        }
        builder.emit(.push(.nil), debug: range)
        buildPairs(state.count + 1, debug: range)
        builder.emit(.push(ref(actor)), debug: range)
        builder.emit(.actor(.become), debug: range)
        if let skip { builder.merge([builder.flow, skip]) }
    }
}
