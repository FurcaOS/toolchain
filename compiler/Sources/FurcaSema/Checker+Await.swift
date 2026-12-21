import FurcaSyntax

/// `await` (grammar §4.7): the static type of the callee decides the
/// request, and the reply has the type that the callee declares.
extension Checker {
    mutating func checkAwait(_ expr: Expr, operand: Expr, failure: AwaitElse?) -> FType {
        switch context.kind {
        case .handler, .boot, .test:
            if context.closure != nil {
                error("'await' is used only in a handler, 'boot' or 'test', not in a function value (§4.7)",
                      at: expr.range)
            }
        default:
            error("'await' is used only in a handler, 'boot' or 'test' (§4.7)", at: expr.range)
        }
        let kind = awaitKind(operand)
        if let kind { model.awaits[expr.id] = kind }
        // The rest of the handler runs in the continuation actor (rule 4).
        context.awaited = true
        if let failure {
            if let kind, !kind.canFail {
                error("only a requestor replies with an error, so this 'await' cannot fail; remove 'else'",
                      at: failure.block.range)
            }
            if let id = model.declared[expr.id] { model.symbolTypes[id] = .any }
            let saved = context.narrowed
            if checkBlock(failure.block, expected: nil) != .never {
                error("the 'else' block of an 'await' ends with 'return' or 'abort' (rule 11)", at: failure.block.range)
            }
            context.narrowed = saved
        }
        return kind?.reply ?? .error
    }

    /// Checks the operand of an `await` and gives the request it makes, or
    /// `nil` after an error.
    private mutating func awaitKind(_ operand: Expr) -> AwaitKind? {
        guard case .call(let callee, let args) = operand.kind else {
            checkExpr(operand, expected: nil)
            error("'await' takes a call of a requestor or service, or a selector message such as 'cell.read()' (rule 6)",
                  at: operand.range)
            return nil
        }
        if case .member = callee.kind {
            pendingSelectorMessage = operand.id
            let operandType = checkExpr(operand, expected: nil)
            pendingSelectorMessage = nil
            guard model.selectorMessages.contains(operand.id), let handler = model.targets[operand.id] else {
                if operandType != .error {
                    error("'await' takes a selector message to an actor or a call of a requestor or service (rule 6)",
                          at: operand.range)
                }
                return nil
            }
            guard case .handler(let h) = model[handler].decl, case .selector(_, _, let replyType) = h.head,
                  let replyType else {
                error("the handler '\(model[handler].name)' declares no reply type, so it cannot be awaited; send the message instead (rule 6)",
                      at: operand.range)
                return nil
            }
            let reply = type(of: replyType)
            model.types[operand.id] = reply
            return .selector(handler: handler, reply: reply)
        }
        let calleeType = checkExpr(callee, expected: nil)
        if let label = args.first(where: { $0.label != nil })?.label {
            error("a requestor or service takes no argument names; remove '\(label.name):'", at: label.range)
        }
        let kind: AwaitKind?
        switch calleeType {
        case .requestor(let input, let output):
            checkRequest(args, against: input, at: operand.range)
            kind = .requestor(reply: output)
        case .service(let input, let output):
            checkRequest(args, against: input, at: operand.range)
            kind = .service(reply: output)
        case .error:
            for arg in args { checkExpr(arg.value, expected: nil) }
            kind = nil
        case .any:
            for arg in args { checkExpr(arg.value, expected: nil) }
            _ = require(.any, fits: .actor, at: callee.range)
            kind = nil
        default:
            for arg in args { checkExpr(arg.value, expected: nil) }
            if isCapabilityType(calleeType) {
                // An actor known only by its own type is awaited like a
                // service, and its reply is an `Any` (§4.7).
                kind = .service(reply: .any)
            } else {
                error("'await' needs a requestor, a service or a selector message, not a value of type '\(describe(calleeType))' (rule 6)",
                      at: callee.range)
                kind = nil
            }
        }
        if let kind { model.types[operand.id] = kind.reply }
        return kind
    }

    /// The arguments of a requestor or service form its input: `undef`
    /// without arguments, the one argument, or the tuple of them.
    private mutating func checkRequest(_ args: [Argument], against input: FType, at range: SourceRange) {
        switch args.count {
        case 0:
            if !types.isSubtype(.undef, input) {
                error("the request needs an input of type '\(describe(input))'", at: range)
            }
        case 1:
            checkHinted(args[0].value, expected: input)
        default:
            var elements: [FType]? = nil
            if case .tuple(let expected) = input, expected.count == args.count { elements = expected }
            let types = args.enumerated().map { index, arg in checkExpr(arg.value, expected: elements?[index]) }
            if !types.contains(.error) { require(.tuple(types), fits: input, at: range) }
        }
    }
}

extension Block {
    /// Whether an `await` occurs in the block, outside function values and
    /// behavior expressions.
    public var containsAwait: Bool { statements.contains(where: \.containsAwait) }
}

extension Stmt {
    public var containsAwait: Bool {
        switch kind {
        case .let(_, _, let value), .var(_, _, let value), .assign(_, _, let value), .expr(let value),
             .become(let value), .assert(let value):
            return value.containsAwait
        case .return(let value), .abort(let value):
            return value?.containsAwait ?? false
        case .send(let message, let to, let via):
            return message.containsAwait || (to?.containsAwait ?? false) || (via?.containsAwait ?? false)
        case .emit(_, let args):
            return args.contains { $0.value.containsAwait }
        case .while(let condition, let body):
            return condition.containsAwait || body.containsAwait
        case .for(_, let sequence, let body):
            return sequence.containsAwait || body.containsAwait
        case .break, .continue, .fn:
            return false
        }
    }
}

extension Condition {
    public var containsAwait: Bool {
        switch self {
        case .expr(let value), .let(_, let value): value.containsAwait
        }
    }
}

extension Expr {
    public var containsAwait: Bool {
        switch kind {
        case .await: return true
        case .literal, .name, .self, .error, .behavior, .lambda: return false
        case .unary(_, let operand), .paren(let operand), .member(let operand, _), .is(let operand, _):
            return operand.containsAwait
        case .binary(_, let left, let right), .index(let left, let right):
            return left.containsAwait || right.containsAwait
        case .call(let callee, let args):
            return callee.containsAwait || args.contains { $0.value.containsAwait }
        case .tuple(let elements):
            return elements.contains(where: \.containsAwait)
        case .list(let elements, let rest):
            return elements.contains(where: \.containsAwait) || (rest?.containsAwait ?? false)
        case .dict(let entries):
            return entries.contains { $0.key.containsAwait || $0.value.containsAwait }
        case .block(let block):
            return block.containsAwait
        case .if(let condition, let then, let other):
            return condition.containsAwait || then.containsAwait || (other?.containsAwait ?? false)
        case .match(let subject, let arms):
            return subject.containsAwait
                || arms.contains { ($0.guardExpr?.containsAwait ?? false) || $0.body.containsAwait }
        }
    }
}
