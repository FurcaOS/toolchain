import FurcaSema
import FurcaSyntax

extension Lowering {
    /// Lowers a block. With `value`, leaves the value of its last
    /// expression statement, or `undef`; the locals of the block are
    /// dropped at its end.
    mutating func lowerBlock(_ block: Block, value: Bool) {
        pushScope()
        let base = builder.depth
        for (index, statement) in block.statements.enumerated() {
            guard builder.isReachable else { break }
            let last = index == block.statements.count - 1
            if last, value, case .expr(let expr) = statement.kind {
                lowerExpr(expr)
            } else {
                lowerStatement(statement)
                if last, value, builder.isReachable { builder.emit(.push(.undef), debug: block.range) }
            }
        }
        if block.statements.isEmpty, value { builder.emit(.push(.undef), debug: block.range) }
        if builder.isReachable {
            let extra = builder.depth - base - (value ? 1 : 0)
            if value { dropUnder(extra, debug: block.range) } else if extra > 0 { builder.emit(.drop(extra)) }
        }
        popScope()
    }

    mutating func lowerStatement(_ statement: Stmt) {
        let range = statement.range
        switch statement.kind {
        case .let(let pattern, _, let value):
            lowerExpr(value)
            bindPattern(pattern, debug: range)
        case .var(let name, _, let value):
            lowerExpr(value)
            if let id = model.declared[statement.id] ?? model.references[statement.id]?.first {
                bind(id, .stack(builder.depth - 1))
            }
            _ = name
        case .assign(_, let op, let value):
            lowerAssignment(statement, op: op, value: value)
        case .expr(let expr):
            lowerExpr(expr)
            if builder.isReachable { builder.emit(.drop(1), debug: range) }
        case .return(let value):
            if let value { lowerExpr(value) } else { builder.emit(.push(.undef), debug: range) }
            guard builder.isReachable else { return }
            switch frame.kind {
            case .function: lowerReturn(debug: range)
            case .handler, .entry: lowerCommit(debug: range)
            }
        case .break:
            leaveLoop(isBreak: true, debug: range)
        case .continue:
            leaveLoop(isBreak: false, debug: range)
        case .send(let message, let to, let via):
            lowerSend(message: message, to: to, via: via, debug: range)
        case .become(let behavior):
            lowerBecome(behavior, debug: range)
        case .abort(let reason):
            if let reason { lowerExpr(reason) } else { builder.emit(.push(.undef), debug: range) }
            builder.emit(.end(.abort), debug: range)
        case .assert(let condition):
            lowerExpr(condition)
            let (pass, fail) = builder.emitIf(debug: range)
            builder.resume(fail)
            lowerAbort(kind: "assert", debug: range)
            builder.resume(pass)
        case .while(let condition, let body):
            lowerWhile(condition, body, debug: range)
        case .for(let pattern, let sequence, let body):
            lowerFor(pattern, in: sequence, body, debug: range)
        case .fn(let fn):
            // A local function is a closure bound like a `let`.
            if let id = model.declared[fn.id] {
                queueFunction(fn)
                lowerFunctionValue(id, debug: range)
                bind(id, .stack(builder.depth - 1))
            }
        case .emit:
            break
        }
    }

    /// Pushes the reason `kind,site` and aborts (object format §8.7).
    mutating func lowerAbort(kind: String, debug range: SourceRange?) {
        let push = builder.emit(.push(.undef), debug: range)
        builder.module[push].op = .push(.pair(.atom(kind), .site(push)))
        builder.emit(.end(.abort), debug: range)
    }

    mutating func lowerAssignment(_ statement: Stmt, op: Operator, value: Expr) {
        let range = statement.range
        guard let id = model.references[statement.id]?.first, let target = local(id) else { return }
        if op == .assign {
            lowerExpr(value)
        } else {
            load(target, debug: range)
            lowerExpr(value)
            let binary: Operator = switch op {
            case .plusAssign: .plus
            case .minusAssign: .minus
            case .starAssign: .star
            case .slashAssign: .slash
            case .percentAssign: .percent
            case .ampersandAssign: .ampersand
            case .barAssign: .bar
            case .caretAssign: .caret
            case .shiftLeftAssign: .shiftLeft
            case .shiftRightAssign: .shiftRight
            default: .shiftRightUnsigned
            }
            emitBinaryOperator(binary, debug: range)
        }
        switch target {
        case .stack(let slot): store(slot: slot, debug: range)
        case .state(let index): storeField(index, debug: range)
        }
    }

    mutating func emitBinaryOperator(_ op: Operator, debug range: SourceRange) {
        switch op {
        case .plus: builder.emit(.alu(.add), debug: range)
        case .minus: builder.emit(.alu(.sub), debug: range)
        case .star: builder.emit(.alu(.mul), debug: range)
        case .slash:
            // `alu div` leaves the remainder under the quotient (vm.md).
            builder.emit(.alu(.div), debug: range)
            builder.emit(.roll(2), debug: range)
            builder.emit(.drop(1), debug: range)
        case .percent:
            builder.emit(.alu(.div), debug: range)
            builder.emit(.drop(1), debug: range)
        case .ampersand: builder.emit(.alu(.and), debug: range)
        case .bar: builder.emit(.alu(.or), debug: range)
        case .caret: builder.emit(.alu(.xor), debug: range)
        case .shiftLeft: builder.emit(.alu(.lsl), debug: range)
        case .shiftRight: builder.emit(.alu(.asr), debug: range)
        default: builder.emit(.alu(.lsr), debug: range)
        }
    }

    // MARK: Conditionals

    mutating func lowerIf(_ condition: Condition, then: Block, else elseBranch: Expr?, debug range: SourceRange) {
        let base = builder.depth
        var thenFlow: Flow
        var elseFlow: Flow
        switch condition {
        case .expr(let expr):
            lowerExpr(expr)
            (thenFlow, elseFlow) = builder.emitIf(debug: range)
            builder.resume(thenFlow)
            lowerBlock(then, value: true)
            thenFlow = builder.flow
        case .let(let pattern, let value):
            lowerExpr(value)
            pushScope()
            let fails = matchPattern(pattern, subject: base, unwrap: model.unwrappingPatterns.contains(pattern.id),
                                     cleanupTo: base, debug: range)
            lowerBlock(then, value: true)
            if builder.isReachable { dropUnder(builder.depth - base - 1, debug: range) }
            popScope()
            thenFlow = builder.flow
            builder.merge(fails)
            elseFlow = builder.flow
        }
        builder.resume(elseFlow)
        if builder.isReachable {
            if let elseBranch { lowerExpr(elseBranch) } else { builder.emit(.push(.undef), debug: range) }
        }
        builder.merge([thenFlow, builder.flow])
    }

    // MARK: Loops

    mutating func leaveLoop(isBreak: Bool, debug range: SourceRange) {
        guard var loop = frame.loops.last else { return }
        let extra = builder.depth - loop.depth
        if extra > 0 { builder.emit(.drop(extra), debug: range) }
        if isBreak { loop.breaks.append(builder.flow) } else { loop.continues.append(builder.flow) }
        frame.loops[frame.loops.count - 1] = loop
        builder.merge([])
    }

    mutating func lowerWhile(_ condition: Condition, _ body: Block, debug range: SourceRange) {
        let base = builder.depth
        let head = InstrID(builder.module.instructions.count)
        frame.loops.append(Loop(depth: base))
        var exits: [Flow] = []
        switch condition {
        case .expr(let expr):
            lowerExpr(expr)
            let (yes, no) = builder.emitIf(debug: range)
            exits.append(no)
            builder.resume(yes)
            lowerBlock(body, value: false)
        case .let(let pattern, let value):
            lowerExpr(value)
            pushScope()
            exits += matchPattern(pattern, subject: base, unwrap: model.unwrappingPatterns.contains(pattern.id),
                                  cleanupTo: base, debug: range)
            lowerBlock(body, value: false)
            if builder.isReachable, builder.depth > base { builder.emit(.drop(builder.depth - base), debug: range) }
            popScope()
        }
        let loop = frame.loops.removeLast()
        builder.merge([builder.flow] + loop.continues)
        builder.link(to: head)
        builder.merge(exits + loop.breaks)
    }

    /// `for p in xs`: over the elements of a list, or the `key, value`
    /// pairs of a dict.
    mutating func lowerFor(_ pattern: Pattern, in sequence: Expr, _ body: Block, debug range: SourceRange) {
        let isDict: Bool = if case .dict = (model.types[sequence.id] ?? .any).unwrapped { true } else { false }
        lowerExpr(sequence)
        let cursor = builder.depth - 1
        let head = InstrID(builder.module.instructions.count)
        builder.emit(.dup(1), debug: range)
        builder.emit(.typeq(.type(isDict ? .dict : .pair)), debug: range)
        let (more, done) = builder.emitIf(debug: range)
        builder.resume(more)
        frame.loops.append(Loop(depth: builder.depth))
        pushScope()
        builder.emit(.dup(1), debug: range)
        if isDict {
            builder.emit(.dup(1), debug: range)
            selectField(0, of: 3, debug: range)
            builder.emit(.roll(2), debug: range)
            selectField(1, of: 3, debug: range)
            buildPairs(2, debug: range)
        } else {
            builder.emit(.nth(1), debug: range)
        }
        bindPattern(pattern, debug: range)
        lowerBlock(body, value: false)
        if builder.isReachable, builder.depth > cursor + 1 { builder.emit(.drop(builder.depth - cursor - 1), debug: range) }
        popScope()
        let loop = frame.loops.removeLast()
        builder.merge([builder.flow] + loop.continues)
        if builder.isReachable {
            // The cursor moves to the rest of the sequence.
            if isDict { selectField(2, of: 3, debug: range) } else { builder.emit(.nth(-1), debug: range) }
            builder.link(to: head)
        }
        builder.merge([done] + loop.breaks)
        builder.emit(.drop(1), debug: range)
    }
}
