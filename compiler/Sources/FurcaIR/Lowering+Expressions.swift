import FurcaSema
import FurcaSyntax

extension Lowering {
    /// Lowers `expr`, which leaves its value on top of the stack.
    mutating func lowerExpr(_ expr: Expr) {
        let range = expr.range
        switch expr.kind {
        case .literal(let literal):
            builder.emit(.push(self.literal(literal)), debug: range)
        case .name:
            lowerName(expr)
        case .self:
            builder.emit(.actor(.self), debug: range)
        case .unary(let op, let operand):
            lowerUnary(expr, op, operand)
        case .binary(let op, let left, let right):
            lowerBinary(expr, op, left, right)
        case .is(let value, let typeExpr):
            lowerExpr(value)
            lowerTypeTest(model.types[expr.id].flatMap { _ in typeOf(typeExpr) } ?? .any, debug: range)
        case .call(let callee, let args):
            lowerCall(expr, callee: callee, args: args)
        case .member(let target, let name):
            lowerMember(expr, target: target, name: name)
        case .index(let target, let key):
            lowerIndex(expr, target: target, key: key)
        case .paren(let inner):
            lowerExpr(inner)
        case .tuple(let elements):
            lowerTuple(elements, debug: range)
        case .list(let elements, let rest):
            lowerList(elements, rest: rest, debug: range)
        case .dict(let entries):
            lowerDict(entries, debug: range)
        case .block(let block):
            lowerBlock(block, value: true)
        case .if(let condition, let then, let elseBranch):
            lowerIf(condition, then: then, else: elseBranch, debug: range)
        case .match(let subject, let arms):
            lowerMatch(subject, arms: arms, debug: range)
        case .lambda(let params, _, let body):
            lowerLambda(expr, params: params, body: body)
        case .behavior, .await, .error:
            // Outside the core subset; semantic analysis reported it.
            builder.emit(.push(.undef), debug: range)
        }
    }

    func typeOf(_ typeExpr: TypeExpr) -> FType {
        model.types[typeExpr.id] ?? TypeSystem(model: model, file: file).type(of: typeExpr, report: nil)
    }

    mutating func lowerName(_ expr: Expr) {
        guard let id = model.targets[expr.id] ?? model.references[expr.id]?.first else {
            builder.emit(.push(.undef), debug: expr.range)
            return
        }
        if let local = local(id) {
            load(local, debug: expr.range)
            return
        }
        switch model[id].kind {
        case .function:
            lowerFunctionValue(id, debug: expr.range)
        case .enumCase:
            builder.emit(.push(ref(id)), debug: expr.range)
        case .recordField:
            // A field of the record whose method this is: from `self`.
            if let owner = model[id].parent, let (index, count) = fieldIndex(owner, model[id].name),
               let selfSlot = receiver {
                load(selfSlot, debug: expr.range)
                selectField(index, of: count, debug: expr.range)
            } else {
                builder.emit(.push(.undef), debug: expr.range)
            }
        default:
            builder.emit(.push(ref(id)), debug: expr.range)
        }
    }

    mutating func lowerUnary(_ expr: Expr, _ op: UnaryOperator, _ operand: Expr) {
        let range = expr.range
        switch op {
        case .negate:
            if case .literal(.integer(let magnitude, let negative)) = operand.kind {
                builder.emit(.push(literal(.integer(magnitude, negative: !negative))), debug: range)
                return
            }
            lowerExpr(operand)
            builder.emit(.push(.fixnum(-1)), debug: range)
            builder.emit(.alu(.mul), debug: range)
        case .complement:
            lowerExpr(operand)
            builder.emit(.alu(.not), debug: range)
        case .not:
            lowerExpr(operand)
            builder.emit(.eq(.false), debug: range)
        case .create:
            lowerExpr(operand)
            builder.emit(.part(1), debug: range)  // the state, then the code on top
            builder.emit(.actor(.create), debug: range)
        }
    }

    mutating func lowerBinary(_ expr: Expr, _ op: Operator, _ left: Expr, _ right: Expr) {
        let range = expr.range
        switch op {
        case .and, .or:
            lowerExpr(left)
            builder.emit(.dup(1), debug: range)
            let (yes, no) = builder.emitIf(debug: range)
            builder.resume(op == .and ? yes : no)
            builder.emit(.drop(1), debug: range)
            lowerExpr(right)
            builder.merge([builder.flow, op == .and ? no : yes])
            return
        case .pipe:
            lowerPipe(expr, left, right)
            return
        default:
            break
        }
        lowerExpr(left)
        lowerExpr(right)
        switch op {
        case .plus: builder.emit(.alu(.add), debug: range)
        case .minus: builder.emit(.alu(.sub), debug: range)
        case .star: builder.emit(.alu(.mul), debug: range)
        case .slash: builder.emit(.alu(.div), debug: range)
        case .percent:
            // a % b = a - (a / b) * b
            builder.emit(.pick(2), debug: range)
            builder.emit(.pick(2), debug: range)
            builder.emit(.alu(.div), debug: range)
            builder.emit(.alu(.mul), debug: range)
            builder.emit(.alu(.sub), debug: range)
        case .ampersand: builder.emit(.alu(.and), debug: range)
        case .bar: builder.emit(.alu(.or), debug: range)
        case .caret: builder.emit(.alu(.xor), debug: range)
        case .shiftLeft: builder.emit(.alu(.lsl), debug: range)
        case .shiftRight: builder.emit(.alu(.asr), debug: range)
        case .shiftRightUnsigned: builder.emit(.alu(.lsr), debug: range)
        case .equal: builder.emit(.cmp(.eq), debug: range)
        case .notEqual: builder.emit(.cmp(.ne), debug: range)
        case .less: builder.emit(.cmp(.lt), debug: range)
        case .lessEqual: builder.emit(.cmp(.le), debug: range)
        case .greater: builder.emit(.cmp(.gt), debug: range)
        case .greaterEqual: builder.emit(.cmp(.ge), debug: range)
        default:
            builder.emit(.drop(1), debug: range)
        }
    }

    mutating func lowerMember(_ expr: Expr, target: Expr, name: Ident) {
        if let id = model.targets[expr.id] {
            switch model[id].kind {
            case .recordField:
                lowerExpr(target)
                if let owner = model[id].parent, let (index, count) = fieldIndex(owner, name.name) {
                    selectField(index, of: count, debug: expr.range)
                }
                return
            case .enumCase, .constant, .importedValue:
                builder.emit(.push(ref(id)), debug: expr.range)
                return
            case .function:
                lowerFunctionValue(id, debug: expr.range)
                return
            case .handler, .event:
                // `Proto.name`: the tag of a member.
                builder.emit(.push(tagValue(id)), debug: expr.range)
                return
            default:
                break
            }
        }
        if case .name = target.kind, let module = model.references[target.id]?.first, model[module].kind == .module,
           let key = importKey(of: module) {
            builder.emit(.push(.ref(IRRef(module: key, name: name.name))), debug: expr.range)
            return
        }
        lowerExpr(target)
    }

    mutating func lowerIndex(_ expr: Expr, target: Expr, key: Expr) {
        let range = expr.range
        let targetType = model.types[target.id] ?? .any
        lowerExpr(target)
        if case .dict = targetType.unwrapped {
            lowerExpr(key)
            builder.emit(.dict(.get), debug: range)
            return
        }
        // A list: the tail after `key` elements, whose head is the element.
        if case .literal(.integer(let n, false)) = key.kind {
            if n > 0 { builder.emit(.nth(-Int(n)), debug: range) }
        } else {
            lowerExpr(key)
            lowerListWalk(debug: range)
        }
        builder.emit(.dup(1), debug: range)
        builder.emit(.typeq(.type(.pair)), debug: range)
        let (pair, other) = builder.emitIf(debug: range)
        builder.resume(other)
        lowerAbort(kind: "index", debug: range)
        builder.resume(pair)
        builder.emit(.nth(1), debug: range)
    }

    /// With a list and a count on the stack, leaves the tail after that
    /// many elements.
    mutating func lowerListWalk(debug range: SourceRange) {
        // list n → loop: while n > 0 { list = list.tail; n -= 1 }
        let head = builder.emit(.dup(1), debug: range)
        builder.emit(.push(.fixnum(0)), debug: range)
        builder.emit(.cmp(.gt), debug: range)
        let (more, done) = builder.emitIf(debug: range)
        builder.resume(more)
        builder.emit(.push(.fixnum(1)), debug: range)
        builder.emit(.alu(.sub), debug: range)
        builder.emit(.roll(2), debug: range)
        builder.emit(.nth(-1), debug: range)
        builder.emit(.roll(2), debug: range)
        builder.link(to: head)
        builder.resume(done)
        builder.emit(.drop(1), debug: range)
    }
}
