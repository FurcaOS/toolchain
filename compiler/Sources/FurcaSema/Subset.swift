import FurcaSyntax

/// Rejects the constructs outside the core subset of this compiler
/// (furca-semantic-analysis spec, "Core subset"): they parse, and are
/// reported as not supported yet at their positions.
struct SubsetChecker {
    let file: SourceFile
    let model: SemanticModel
    var diagnostics: DiagnosticEngine

    private mutating func unsupported(_ what: String, at range: SourceRange) {
        diagnostics.error("\(what) not supported yet", in: file, at: range.range)
    }

    mutating func check(_ module: Module) {
        for item in module.items {
            let decl = item.decl
            switch decl.kind {
            case .const(let c): check(c.value)
            case .typeAlias: break
            case .fn(let f): check(f)
            case .record(let r):
                for field in r.fields ?? [] { check(field) }
                for method in r.methods { check(method) }
            case .enum(let e):
                for c in e.cases { for field in c.fields ?? [] { check(field) } }
                for method in e.methods { check(method) }
            case .protocol(let p):
                for member in p.members {
                    switch member {
                    case .method(let m): check(m)
                    case .handler(let h): check(h)
                    case .event(let e): unsupported("events are", at: e.range)
                    }
                }
            case .projection:
                unsupported("projections are", at: decl.range)
            case .mixin:
                unsupported("mixins are", at: decl.range)
            case .actor(let a):
                for param in a.stateParams ?? [] { check(param) }
                for conformance in a.conformances {
                    if let id = model.references[conformance.id]?.first,
                       case .builtinType(let builtin) = model[id].kind,
                       builtin == .requestor || builtin == .service {
                        unsupported("'\(builtin.rawValue)' conformances are", at: conformance.range)
                    }
                }
                for mixin in a.mixins { unsupported("mixins are", at: mixin.range) }
                check(a.body)
            case .boot(let b): check(b.body)
            case .test(let t): check(t.body)
            }
        }
    }

    private mutating func check(_ param: Param) {
        if let value = param.defaultValue { check(value) }
    }

    private mutating func check(_ fn: FnDecl) {
        for param in fn.params { check(param) }
        switch fn.body {
        case .block(let block): check(block)
        case .expr(let expr): check(expr)
        case nil: break
        }
    }

    private mutating func check(_ body: ActorBody) {
        for member in body.members {
            switch member {
            case .field(let f): check(f.value)
            case .method(let m): check(m)
            case .handler(let h): check(h)
            }
        }
    }

    private mutating func check(_ handler: Handler) {
        if case .event = handler.head {
            unsupported("event handlers are", at: handler.range)
            return
        }
        if case .selector(_, let params, _) = handler.head { for param in params { check(param) } }
        if let guardExpr = handler.guardExpr { check(guardExpr) }
        if let body = handler.body { check(body) }
    }

    private mutating func check(_ block: Block) {
        for statement in block.statements { check(statement) }
    }

    private mutating func check(_ statement: Stmt) {
        switch statement.kind {
        case .let(let pattern, _, let value):
            check(pattern)
            check(value)
        case .var(_, _, let value), .assign(_, _, let value), .expr(let value), .become(let value),
             .assert(let value):
            check(value)
        case .return(let value), .abort(let value):
            if let value { check(value) }
        case .break, .continue: break
        case .send(let message, let to, let via):
            check(message)
            if let to { check(to) }
            if let via { check(via) }
        case .emit:
            unsupported("'emit' is", at: statement.range)
        case .while(let condition, let body):
            check(condition)
            check(body)
        case .for(let pattern, let sequence, let body):
            check(pattern)
            check(sequence)
            check(body)
        case .fn(let fn): check(fn)
        }
    }

    private mutating func check(_ condition: Condition) {
        switch condition {
        case .expr(let expr): check(expr)
        case .let(let pattern, let value):
            check(pattern)
            check(value)
        }
    }

    private mutating func check(_ pattern: Pattern) {
        switch pattern.kind {
        case .tagExpr(let expr): check(expr)
        case .constructor(_, let args): for arg in args ?? [] { check(arg.pattern) }
        case .tuple(let elements), .or(let elements): for element in elements { check(element) }
        case .list(let elements, let rest):
            for element in elements { check(element) }
            if let rest { check(rest) }
        case .as(let inner, _), .typed(let inner, _): check(inner)
        default: break
        }
    }

    private mutating func check(_ expr: Expr) {
        switch expr.kind {
        case .literal, .name, .self, .error: break
        case .unary(_, let operand), .paren(let operand), .member(let operand, _), .is(let operand, _):
            check(operand)
        case .binary(_, let left, let right), .index(let left, let right):
            check(left)
            check(right)
        case .call(let callee, let args):
            check(callee)
            for arg in args { check(arg.value) }
        case .tuple(let elements):
            for element in elements { check(element) }
        case .list(let elements, let rest):
            for element in elements { check(element) }
            if let rest { check(rest) }
        case .dict(let entries):
            for entry in entries {
                check(entry.key)
                check(entry.value)
            }
        case .block(let block): check(block)
        case .if(let condition, let then, let elseBranch):
            check(condition)
            check(then)
            if let elseBranch { check(elseBranch) }
        case .match(let subject, let arms):
            check(subject)
            for arm in arms {
                check(arm.pattern)
                if let guardExpr = arm.guardExpr { check(guardExpr) }
                check(arm.body)
            }
        case .behavior:
            unsupported("behavior expressions are", at: expr.range)
        case .lambda(let params, _, let body):
            for param in params { check(param) }
            switch body {
            case .block(let block): check(block)
            case .expr(let value): check(value)
            }
        case .await(let operand, let failure):
            check(operand)
            if let failure { check(failure.block) }
        }
    }
}
