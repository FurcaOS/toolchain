import FurcaSema
import FurcaSyntax

/// Patterns, `match` and type tests (grammar §4.9, §7). A pattern is
/// matched against a subject at a fixed stack position; the parts that
/// it takes apart stay on the stack as locals, and its names are bound to
/// them. Each failed test leaves a flow that has dropped back to a given
/// depth.
extension Lowering {
    /// Matches the value on top of the stack against an irrefutable or
    /// checked pattern of a `let`, `for` or parameter: a failure aborts
    /// with `#pattern`.
    mutating func bindPattern(_ pattern: Pattern, debug range: SourceRange) {
        let subject = builder.depth - 1
        let fails = matchPattern(pattern, subject: subject, unwrap: false, cleanupTo: subject + 1, debug: range)
        guard !fails.isEmpty else { return }
        let success = builder.flow
        builder.merge(fails)
        lowerAbort(kind: "pattern", debug: range)
        builder.resume(success)
    }

    /// Emits the tests of `pattern` against the value at `subject`.
    /// Returns the flows of failed tests, at depth `cleanupTo`.
    mutating func matchPattern(_ pattern: Pattern, subject: Int, unwrap: Bool, cleanupTo: Int,
                               debug range: SourceRange) -> [Flow] {
        var matcher = PatternMatcher(cleanupTo: cleanupTo)
        if unwrap {
            load(.stack(subject), debug: range)
            builder.emit(.eq(.undef), debug: range)
            matcher.test(&self, failWhen: true, debug: range)
        }
        match(pattern, subject: subject, &matcher)
        return matcher.fails
    }

    struct PatternMatcher {
        let cleanupTo: Int
        var fails: [Flow] = []

        /// With a Bool on top, fails when it is `failWhen`.
        mutating func test(_ lowering: inout Lowering, failWhen: Bool = false, debug range: SourceRange) {
            let (yes, no) = lowering.builder.emitIf(debug: range)
            lowering.builder.resume(failWhen ? yes : no)
            let extra = lowering.builder.depth - cleanupTo
            if extra > 0 { lowering.builder.emit(.drop(extra), debug: range) }
            fails.append(lowering.builder.flow)
            lowering.builder.resume(failWhen ? no : yes)
        }
    }

    private mutating func match(_ pattern: Pattern, subject: Int, _ matcher: inout PatternMatcher) {
        let range = pattern.range
        switch pattern.kind {
        case .wildcard, .error:
            break
        case .binding:
            if let id = model.declared[pattern.id] { bind(id, .stack(subject)) }
        case .literal(let literal):
            load(.stack(subject), debug: range)
            builder.emit(.eq(self.literal(literal)), debug: range)
            matcher.test(&self, debug: range)
        case .tagPath, .tagExpr:
            load(.stack(subject), debug: range)
            lowerTagPatternValue(pattern)
            builder.emit(.cmp(.eq), debug: range)
            matcher.test(&self, debug: range)
        case .constructor(_, let args):
            guard let target = model.targets[pattern.id] else { break }
            load(.stack(subject), debug: range)
            if model[target].kind == .enumCase, (constructorParams(target).isEmpty && caseHasNoFields(target)) {
                builder.emit(.eq(ref(target)), debug: range)
            } else {
                builder.emit(.typeq(.ref(IRRef(name: typeName(target)))), debug: range)
            }
            matcher.test(&self, debug: range)
            let params = constructorParams(target)
            var position = 0
            for arg in args ?? [] {
                let index: Int
                if let label = arg.label {
                    guard let found = params.firstIndex(where: { $0.name.name == label.name }) else { continue }
                    index = found
                } else {
                    index = position
                    position += 1
                }
                if case .wildcard = arg.pattern.kind { continue }
                load(.stack(subject), debug: range)
                selectField(index, of: params.count, debug: range)
                match(arg.pattern, subject: builder.depth - 1, &matcher)
            }
        case .tuple(let elements):
            // `a,b,c`: the first n-1 tails are pairs.
            for k in 0..<max(elements.count - 1, 0) {
                load(.stack(subject), debug: range)
                if k > 0 { builder.emit(.nth(-k), debug: range) }
                builder.emit(.typeq(.type(.pair)), debug: range)
                matcher.test(&self, debug: range)
            }
            for (k, element) in elements.enumerated() {
                if case .wildcard = element.kind { continue }
                load(.stack(subject), debug: range)
                if k < elements.count - 1 {
                    builder.emit(.nth(k + 1), debug: range)
                } else if k > 0 {
                    builder.emit(.nth(-k), debug: range)
                }
                match(element, subject: builder.depth - 1, &matcher)
            }
        case .list(let elements, let rest):
            for k in 0..<elements.count {
                load(.stack(subject), debug: range)
                if k > 0 { builder.emit(.nth(-k), debug: range) }
                builder.emit(.typeq(.type(.pair)), debug: range)
                matcher.test(&self, debug: range)
            }
            if rest == nil {
                load(.stack(subject), debug: range)
                if !elements.isEmpty { builder.emit(.nth(-elements.count), debug: range) }
                builder.emit(.eq(.nil), debug: range)
                matcher.test(&self, debug: range)
            }
            for (k, element) in elements.enumerated() {
                if case .wildcard = element.kind { continue }
                load(.stack(subject), debug: range)
                builder.emit(.nth(k + 1), debug: range)
                match(element, subject: builder.depth - 1, &matcher)
            }
            if let rest {
                load(.stack(subject), debug: range)
                if !elements.isEmpty { builder.emit(.nth(-elements.count), debug: range) }
                match(rest, subject: builder.depth - 1, &matcher)
            }
        case .or(let alternatives):
            matchAlternatives(alternatives, subject: subject, &matcher, debug: range)
        case .as(let inner, _):
            match(inner, subject: subject, &matcher)
            if let id = model.declared[pattern.id] { bind(id, .stack(subject)) }
        case .typed(let inner, let typeExpr):
            let type = typeOf(typeExpr)
            if !isTrivialTest(type) {
                load(.stack(subject), debug: range)
                lowerTypeTest(type, debug: range)
                matcher.test(&self, debug: range)
            }
            match(inner, subject: subject, &matcher)
        }
    }

    private func caseHasNoFields(_ id: SymbolID) -> Bool {
        if case .enumCase(let c) = model[id].decl { return c.fields == nil }
        return false
    }

    /// `$x`: the value of a name or a tag.
    private mutating func lowerTagPatternValue(_ pattern: Pattern) {
        if let target = model.targets[pattern.id] {
            switch model[target].kind {
            case .handler, .event:
                builder.emit(.push(tagValue(target)), debug: pattern.range)
            default:
                builder.emit(.push(ref(target)), debug: pattern.range)
            }
            return
        }
        switch pattern.kind {
        case .tagExpr(let expr): lowerExpr(expr)
        default:
            if let id = model.references[pattern.id]?.first {
                if let local = local(id) { load(local, debug: pattern.range) } else {
                    builder.emit(.push(ref(id)), debug: pattern.range)
                }
            } else {
                builder.emit(.push(.undef), debug: pattern.range)
            }
        }
    }

    /// The alternatives of an or-pattern bind the same names: each
    /// successful alternative leaves their values in the same order on
    /// top of the stack.
    private mutating func matchAlternatives(_ alternatives: [Pattern], subject: Int, _ matcher: inout PatternMatcher,
                                            debug range: SourceRange) {
        let base = builder.depth
        var names: [String] = []
        var symbols: [String: [SymbolID]] = [:]
        func collect(_ p: Pattern) {
            switch p.kind {
            case .binding(let name):
                if let id = model.declared[p.id] {
                    if symbols[name.name] == nil { names.append(name.name) }
                    symbols[name.name, default: []].append(id)
                }
            case .as(let inner, let name):
                collect(inner)
                if let id = model.declared[p.id] {
                    if symbols[name.name] == nil { names.append(name.name) }
                    symbols[name.name, default: []].append(id)
                }
            case .constructor(_, let args): for arg in args ?? [] { collect(arg.pattern) }
            case .tuple(let ps), .or(let ps): ps.forEach(collect)
            case .list(let ps, let rest):
                ps.forEach(collect)
                if let rest { collect(rest) }
            case .typed(let inner, _): collect(inner)
            default: break
            }
        }
        alternatives.forEach(collect)
        var successes: [Flow] = []
        var next: [Flow] = []
        for (index, alternative) in alternatives.enumerated() {
            if index > 0 {
                builder.merge(next)
                guard builder.isReachable else { break }
            }
            pushScope()
            var inner = PatternMatcher(cleanupTo: base)
            match(alternative, subject: subject, &inner)
            // The values of the names, in order, then drop the parts.
            let parts = builder.depth - base
            for name in names {
                var found: Local? = nil
                for id in symbols[name]! where found == nil { found = local(id) }
                if let found { load(found, debug: range) } else { builder.emit(.push(.undef), debug: range) }
            }
            if parts > 0 {
                for _ in names { builder.emit(.roll(-(parts + names.count)), debug: range) }
                builder.emit(.drop(parts), debug: range)
            }
            popScope()
            successes.append(builder.flow)
            next = inner.fails
        }
        // The last alternative's failures fail the whole pattern.
        builder.merge(next)
        if builder.isReachable {
            let extra = builder.depth - matcher.cleanupTo
            if extra > 0 { builder.emit(.drop(extra), debug: range) }
            matcher.fails.append(builder.flow)
        }
        builder.merge(successes)
        for (offset, name) in names.enumerated() {
            for id in symbols[name]! { bind(id, .stack(base + offset)) }
        }
    }

    // MARK: Type tests

    func isTrivialTest(_ type: FType) -> Bool {
        switch type {
        case .any, .error, .never, .typeParam: true
        default: false
        }
    }

    /// Replaces the value on top of the stack by whether it has `type`.
    mutating func lowerTypeTest(_ type: FType, debug range: SourceRange?) {
        switch type {
        case .any, .error, .never, .typeParam:
            builder.emit(.drop(1), debug: range)
            builder.emit(.push(.true), debug: range)
        case .fixnum:
            builder.emit(.typeq(.type(.fixnum)), debug: range)
        case .bool:
            lowerEither(debug: range, { $0.builder.emit(.eq(.true), debug: range) },
                        { $0.builder.emit(.eq(.false), debug: range) })
        case .undef:
            builder.emit(.eq(.undef), debug: range)
        case .symbol:
            builder.emit(.typeq(.symbolType), debug: range)
        case .actor, .requestor, .service:
            builder.emit(.typeq(.type(.actor)), debug: range)
        case .sponsor:
            builder.emit(.typeq(.type(.sponsor)), debug: range)
        case .type:
            builder.emit(.typeq(.type(.type)), debug: range)
        case .pair, .tuple, .behavior, .function:
            builder.emit(.typeq(.type(.pair)), debug: range)
        case .list:
            lowerEither(debug: range, { $0.builder.emit(.eq(.nil), debug: range) },
                        { $0.builder.emit(.typeq(.type(.pair)), debug: range) })
        case .dict:
            lowerEither(debug: range, { $0.builder.emit(.eq(.nil), debug: range) },
                        { $0.builder.emit(.typeq(.type(.dict)), debug: range) })
        case .optional(let inner):
            lowerEither(debug: range, { $0.builder.emit(.eq(.undef), debug: range) },
                        { $0.lowerTypeTest(inner, debug: range) })
        case .nominal(let id, _):
            switch model[id].kind {
            case .record:
                builder.emit(.typeq(.ref(IRRef(name: typeName(id)))), debug: range)
            case .enumType:
                let cases = (model.memberOrder[id] ?? []).filter { model[$0].kind == .enumCase }
                let tests: [(inout Lowering) -> Void] = cases.map { c in
                    { $0.builder.emit(.typeq(.ref(IRRef(name: $0.typeName(c)))), debug: range) }
                }
                lowerAny(tests, debug: range)
            default:
                builder.emit(.typeq(.type(.actor)), debug: range)
            }
        }
    }

    /// With a value on top, pushes whether one of two tests holds for it.
    private mutating func lowerEither(debug range: SourceRange?, _ first: @escaping (inout Lowering) -> Void,
                                      _ second: @escaping (inout Lowering) -> Void) {
        lowerAny([first, second], debug: range)
    }

    private mutating func lowerAny(_ tests: [(inout Lowering) -> Void], debug range: SourceRange?) {
        guard !tests.isEmpty else {
            builder.emit(.drop(1), debug: range)
            builder.emit(.push(.false), debug: range)
            return
        }
        var successes: [Flow] = []
        for (index, test) in tests.enumerated() {
            if index == tests.count - 1 {
                test(&self)
                break
            }
            builder.emit(.dup(1), debug: range)
            test(&self)
            let (yes, no) = builder.emitIf(debug: range)
            builder.resume(yes)
            builder.emit(.drop(1), debug: range)
            builder.emit(.push(.true), debug: range)
            successes.append(builder.flow)
            builder.resume(no)
        }
        builder.merge(successes + [builder.flow])
    }

    // MARK: match

    mutating func lowerMatch(_ subject: Expr, arms: [MatchArm], debug range: SourceRange) {
        let base = builder.depth
        lowerExpr(subject)
        var results: [Flow] = []
        for arm in arms {
            guard builder.isReachable else { break }
            pushScope()
            var fails = matchPattern(arm.pattern, subject: base, unwrap: false, cleanupTo: base + 1, debug: arm.range)
            if let guardExpr = arm.guardExpr {
                lowerExpr(guardExpr)
                var matcher = PatternMatcher(cleanupTo: base + 1)
                matcher.test(&self, debug: guardExpr.range)
                fails += matcher.fails
            }
            lowerExpr(arm.body)
            if builder.isReachable { dropUnder(builder.depth - base - 1, debug: arm.range) }
            popScope()
            results.append(builder.flow)
            builder.merge(fails)
        }
        if builder.isReachable { lowerAbort(kind: "pattern", debug: range) }
        builder.merge(results)
    }
}
