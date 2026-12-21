import FurcaSyntax

extension Checker {
    /// Checks a pattern against the type of the values it is matched with,
    /// types its bindings and returns the type of the values it matches.
    @discardableResult
    mutating func checkPattern(_ pattern: Pattern, against type: FType) -> FType {
        let matched = inferPattern(pattern, against: type)
        model.types[pattern.id] = matched
        return matched
    }

    private mutating func inferPattern(_ pattern: Pattern, against type: FType) -> FType {
        switch pattern.kind {
        case .wildcard, .error:
            return type
        case .binding:
            if let id = model.declared[pattern.id] { model.symbolTypes[id] = type }
            return type
        case .literal(let literal):
            let literalType = checkLiteral(literal, at: pattern.range)
            if !canMatch(literalType, type) {
                error("a pattern of type '\(describe(literalType))' never matches a value of type '\(describe(type))'",
                      at: pattern.range)
            }
            return literalType
        case .tagPath(let path):
            return checkTagPath(pattern, path)
        case .tagExpr(let expr):
            return checkExpr(expr, expected: nil)
        case .constructor(let path, let args):
            return checkConstructorPattern(pattern, path: path, args: args, against: type)
        case .tuple(let elements):
            let elementTypes: [FType]
            switch type {
            case .tuple(let ts) where ts.count == elements.count: elementTypes = ts
            case .any, .error: elementTypes = Array(repeating: type, count: elements.count)
            case .pair(let h, let t) where elements.count == 2: elementTypes = [h, t]
            default:
                error("a tuple pattern of \(elements.count) elements never matches a value of type '\(describe(type))'",
                      at: pattern.range)
                elementTypes = Array(repeating: .error, count: elements.count)
            }
            return .tuple(zip(elements, elementTypes).map { checkPattern($0, against: $1) })
        case .list(let elements, let rest):
            let element: FType
            switch type.unwrapped {
            case .list(let e): element = e
            case .any, .error: element = type
            default:
                error("a list pattern never matches a value of type '\(describe(type))'", at: pattern.range)
                element = .error
            }
            for item in elements { checkPattern(item, against: element) }
            if let rest { checkPattern(rest, against: element == .any ? .any : .list(element)) }
            return .list(element)
        case .or(let alternatives):
            var result: FType = .never
            for alternative in alternatives {
                result = types.join(result, checkPattern(alternative, against: type))
            }
            return result
        case .as(let inner, _):
            let matched = checkPattern(inner, against: type)
            if let id = model.declared[pattern.id] { model.symbolTypes[id] = matched }
            return matched
        case .typed(let inner, let typeExpr):
            let narrowed = self.type(of: typeExpr)
            if !canMatch(narrowed, type) {
                error("a value of type '\(describe(type))' is never a '\(describe(narrowed))'", at: pattern.range)
            }
            return checkPattern(inner, against: types.isSubtype(type, narrowed) ? type : narrowed)
        }
    }

    /// Whether a value of type `value` can be of type `pattern`.
    func canMatch(_ pattern: FType, _ value: FType) -> Bool {
        types.isSubtype(pattern, value) || types.isSubtype(value, pattern)
            || (pattern == .undef && value.admitsUndef)
            || types.isSubtype(pattern, value.unwrapped) || (isCapabilityType(pattern) && isCapabilityType(value))
    }

    /// `$x`, `$Cell.read`: the value of an existing name or a tag.
    private mutating func checkTagPath(_ pattern: Pattern, _ path: [Ident]) -> FType {
        guard let first = model.references[pattern.id]?.first else { return .error }
        if path.count == 1 { return symbolType(first) }
        switch model[first].kind {
        case .protocolType, .actorType:
            guard path.count == 2, let member = tagMember(of: first, named: path[1].name) else {
                error("'\(model[first].name)' has no handler or event '\(path[1].name)'", at: path[1].range)
                return .error
            }
            model.targets[pattern.id] = member
            return .fixnum
        case .enumType:
            guard let member = model.members(of: first, named: path[1].name).first(where: { model[$0].kind == .enumCase })
            else {
                error("the enum '\(model[first].name)' has no case '\(path[1].name)'", at: path[1].range)
                return .error
            }
            model.targets[pattern.id] = member
            return .nominal(first, types.typeParams(of: first).map { _ in .error })
        default:
            error("'$\(path.map(\.name).joined(separator: "."))' names no value", at: pattern.range)
            return .error
        }
    }

    /// The record or enum case that a constructor pattern names: through
    /// its path, or by its bare name among the cases of the matched enum.
    private mutating func constructorTarget(_ pattern: Pattern, path: [Ident], against type: FType) -> SymbolID? {
        let name = path[path.count - 1]
        if let first = model.references[pattern.id]?.first {
            var owner = first
            for segment in path.dropFirst() {
                guard let member = model.members(of: owner, named: segment.name).first else {
                    error("'\(model[owner].name)' has no member '\(segment.name)'", at: segment.range)
                    return nil
                }
                owner = member
            }
            switch model[owner].kind {
            case .record, .enumCase: return owner
            default:
                error("'\(name.name)' is neither a record nor an enum case", at: name.range)
                return nil
            }
        }
        if path.count == 1, case .nominal(let enumID, _) = type.unwrapped, model[enumID].kind == .enumType,
           let found = model.members(of: enumID, named: name.name).first(where: { model[$0].kind == .enumCase }) {
            return found
        }
        // A bare case name with no enum to look in: one case of that name
        // among the enums of the module.
        let candidates = model.symbols.filter { $0.kind == .enumCase && $0.name == name.name && $0.origin == nil }
        if candidates.count == 1 { return candidates[0].id }
        if candidates.count > 1 {
            error("'\(name.name)' is a case of several enums; write the enum, as in 'E.\(name.name)'", at: name.range)
        } else {
            error("cannot find the record or enum case '\(name.name)'", at: name.range)
        }
        return nil
    }

    private mutating func checkConstructorPattern(_ pattern: Pattern, path: [Ident], args: [PatternArg]?,
                                                  against type: FType) -> FType {
        guard let target = constructorTarget(pattern, path: path, against: type) else {
            for arg in args ?? [] { checkPattern(arg.pattern, against: .error) }
            return .error
        }
        model.targets[pattern.id] = target
        let owner = model[target].kind == .enumCase ? model[target].parent! : target
        var typeArgs = types.typeParams(of: owner).map { _ in FType.error }
        if case .nominal(let id, let args) = type.unwrapped, id == owner { typeArgs = args }
        guard let (params, result) = constructor(target, typeArgs: typeArgs) else { return .error }
        if !canMatch(result, type) {
            error("a '\(model[owner].name)' pattern never matches a value of type '\(describe(type))'", at: pattern.range)
        }
        var hasFields = true
        if case .enumCase(let c) = model[target].decl { hasFields = c.fields != nil }
        if case .decl(let d) = model[target].decl, case .record(let r) = d.kind { hasFields = r.fields != nil }
        guard let args else {
            if hasFields && !params.isEmpty {
                error("'\(model[target].name)' has fields; match them with '\(model[target].name)(…)'", at: pattern.range)
            }
            return result
        }
        if !hasFields {
            error("'\(model[target].name)' has no fields; write it without '(…)'", at: pattern.range)
            for arg in args { checkPattern(arg.pattern, against: .error) }
            return result
        }
        var position = 0
        var used = Set<Int>()
        for arg in args {
            let slot: Int?
            if let label = arg.label {
                slot = params.firstIndex { $0.name == label.name }
                if slot == nil { error("'\(model[target].name)' has no field '\(label.name)'", at: label.range) }
            } else {
                slot = position < params.count ? position : nil
                if slot == nil {
                    error("'\(model[target].name)' has \(params.count) fields", at: arg.range)
                }
                position += 1
            }
            if let slot { used.insert(slot) }
            checkPattern(arg.pattern, against: slot.map { params[$0].type } ?? .error)
        }
        if args.allSatisfy({ $0.label == nil }) && args.count < params.count {
            error("'\(model[target].name)' has \(params.count) fields; match the rest with '_'", at: pattern.range)
        }
        return result
    }

    // MARK: match

    mutating func checkMatch(_ expr: Expr, subject: Expr, arms: [MatchArm], expected: FType?) -> FType {
        let subjectType = checkExpr(subject, expected: nil)
        var result: FType = .never
        var saved = context
        var armType = subjectType
        for arm in arms {
            checkPattern(arm.pattern, against: armType)
            if let guardExpr = arm.guardExpr { checkExpr(guardExpr, expected: .bool) }
            // The arms after one that matches `undef` see a `T` (§4.10).
            if arm.guardExpr == nil, case .optional(let inner) = armType, case .undef = space(arm.pattern) {
                armType = inner
                if let (id, _) = localName(subject) { saved.narrowed[id] = inner }
                context.narrowed = saved.narrowed
            }
            let body = checkHinted(arm.body, expected: expected)
            result = types.join(result, body)
            let returns = context.returns
            context = saved
            context.returns = returns
        }
        checkExhaustive(arms.filter { $0.guardExpr == nil }.map(\.pattern), type: subjectType, at: subject.range)
        return result == .never && arms.isEmpty ? .never : result
    }
}

// MARK: Exhaustiveness (rule 20)

/// A pattern reduced to what decides coverage.
indirect enum Space {
    case any
    case constructor(SymbolID, [Space])
    case bool(Bool)
    case undef
    case empty
    case cons(Space, Space)
    case tuple([Space])
    case or([Space])
    /// The values of a type, from `x is T`.
    case instance(FType)
    /// A literal or a test that covers only some values.
    case some
}

extension Checker {
    func space(_ pattern: Pattern) -> Space {
        switch pattern.kind {
        case .wildcard, .binding: return .any
        case .as(let inner, _): return space(inner)
        case .typed(let inner, let typeExpr):
            // `x is T` covers the values of type `T`.
            guard case .any = space(inner) else { return .some }
            return .instance(types.type(of: typeExpr, report: nil))
        case .literal(.bool(let value)): return .bool(value)
        case .literal(.undef): return .undef
        case .literal(.nil): return .empty
        case .literal: return .some
        case .constructor(_, let args):
            guard let target = model.targets[pattern.id] else { return .any }
            return .constructor(target, (args ?? []).map { space($0.pattern) })
        case .tuple(let elements): return .tuple(elements.map(space))
        case .list(let elements, let rest):
            var tail: Space = rest.map(space) ?? .empty
            for element in elements.reversed() { tail = .cons(space(element), tail) }
            return tail
        case .or(let alternatives): return .or(alternatives.map(space))
        case .tagPath, .tagExpr, .error: return .some
        }
    }

    /// The constructors of a type with finitely many, each with the types
    /// of its fields; `nil` for other types.
    private mutating func constructors(of type: FType) -> [(Space, [FType])]? {
        switch type {
        case .bool: return [(.bool(true), []), (.bool(false), [])]
        case .undef: return [(.undef, [])]
        case .optional(let inner): return [(.undef, []), (.any, [inner])]
        case .list(let element): return [(.empty, []), (.cons(.any, .any), [element, .list(element)])]
        case .tuple(let elements): return [(.tuple([]), elements)]
        case .nominal(let id, let args):
            let map = Dictionary(uniqueKeysWithValues: zip(types.typeParams(of: id), args))
            switch model[id].kind {
            case .enumType:
                var result: [(Space, [FType])] = []
                for c in model.memberOrder[id] ?? [] where model[c].kind == .enumCase {
                    guard case .enumCase(let decl) = model[c].decl else { continue }
                    let fields = (decl.fields ?? []).map { types.substitute(declaredType(of: $0, what: "field"), map) }
                    result.append((.constructor(c, []), fields))
                }
                return result
            case .record:
                guard case .decl(let d) = model[id].decl, case .record(let r) = d.kind else { return nil }
                let fields = (r.fields ?? []).map { types.substitute(declaredType(of: $0, what: "field"), map) }
                return [(.constructor(id, []), fields)]
            default: return nil
            }
        default: return nil
        }
    }

    /// The fields of `space` when it matches the constructor `ctor` of a
    /// type, or `nil` when it does not match it.
    private func specialize(_ space: Space, _ ctor: Space, arity: Int, optional: Bool) -> [Space]? {
        switch (space, ctor) {
        case (.any, _): return Array(repeating: .any, count: arity)
        case (.bool(let a), .bool(let b)): return a == b ? [] : nil
        case (.undef, .undef): return []
        case (.undef, _): return nil
        case (_, .any) where optional: return [space]  // the value of a `T?` that is a `T`
        case (.empty, .empty): return []
        case (.cons(let h, let t), .cons): return [h, t]
        case (.tuple(let elements), .tuple): return elements.count == arity ? elements : nil
        case (.constructor(let a, let fields), .constructor(let b, _)):
            guard a == b else { return nil }
            return fields.count == arity ? fields : Array(repeating: .any, count: arity)
        default: return nil
        }
    }

    /// Whether the rows of spaces cover every tuple of values of `types`.
    mutating func covers(_ rows: [[Space]], _ columnTypes: [FType]) -> Bool {
        guard let first = columnTypes.first else { return !rows.isEmpty }
        let rows = rows.flatMap(expandOr).map { row -> [Space] in
            // `x is T` over a column whose values are all `T`s is a name.
            guard case .instance(let t) = row[0], types.isSubtype(first, t) else { return row }
            return [.any] + row.dropFirst()
        }
        if rows.contains(where: { $0.allSatisfy { if case .any = $0 { true } else { false } } }) { return true }
        // A column that only wildcards cover is dropped: splitting it into
        // constructors would split the tail of a list again without end.
        if rows.allSatisfy({ if case .any = $0[0] { true } else { false } }) {
            return covers(rows.map { Array($0.dropFirst()) }, Array(columnTypes.dropFirst()))
        }
        guard let ctors = constructors(of: first) else {
            let rest = rows.compactMap { row -> [Space]? in
                if case .any = row[0] { return Array(row.dropFirst()) }
                return nil
            }
            return covers(rest, Array(columnTypes.dropFirst()))
        }
        let optional = if case .optional = first { true } else { false }
        for (ctor, fieldTypes) in ctors {
            let specialized = rows.compactMap { row -> [Space]? in
                specialize(row[0], ctor, arity: fieldTypes.count, optional: optional).map { $0 + row.dropFirst() }
            }
            if !covers(specialized, fieldTypes + columnTypes.dropFirst()) { return false }
        }
        return true
    }

    private func expandOr(_ row: [Space]) -> [[Space]] {
        guard let index = row.firstIndex(where: { if case .or = $0 { true } else { false } }),
              case .or(let alternatives) = row[index] else { return [row] }
        return alternatives.flatMap { alternative in
            var copy = row
            copy[index] = alternative
            return expandOr(copy)
        }
    }

    mutating func checkExhaustive(_ patterns: [Pattern], type: FType, at range: SourceRange) {
        guard type != .error, type != .never else { return }
        let rows = patterns.map { [space($0)] }
        if covers(rows, [type]) { return }
        if case .nominal(let id, _) = type.unwrapped, model[id].kind == .enumType {
            var missing: [String] = []
            for c in (model.memberOrder[id] ?? []) where model[c].kind == .enumCase {
                let arity = (constructors(of: type.unwrapped)?.first { if case .constructor(let x, _) = $0.0 { x == c } else { false } }?.1.count) ?? 0
                let caseRows = rows.flatMap(expandOr).compactMap { row in
                    specialize(row[0], .constructor(c, []), arity: arity, optional: false)
                }
                let fieldTypes = constructors(of: type.unwrapped)?.first { if case .constructor(let x, _) = $0.0 { x == c } else { false } }?.1 ?? []
                if !covers(caseRows, fieldTypes) { missing.append(model[c].name) }
            }
            if !missing.isEmpty {
                let list = missing.map { "'\($0)'" }.joined(separator: ", ")
                let noun = missing.count == 1 ? "the case \(list) is" : "the cases \(list) are"
                error("the match is not exhaustive: \(noun) not covered (rule 20)", at: range)
                return
            }
        }
        if case .optional = type, !rows.flatMap(expandOr).contains(where: { if case .undef = $0[0] { true } else { false } }) {
            error("the match is not exhaustive: 'undef' is not covered (rule 20)", at: range)
            return
        }
        if case .list(let element) = type {
            let all = rows.flatMap(expandOr)
            let empty = all.compactMap { specialize($0[0], .empty, arity: 0, optional: false) }
            if empty.isEmpty {
                error("the match is not exhaustive: '[]' is not covered (rule 20)", at: range)
                return
            }
            let cons = all.compactMap { specialize($0[0], .cons(.any, .any), arity: 2, optional: false) }
            if !covers(cons, [element, type]) {
                error("the match is not exhaustive: some lists of the form '[x, ...rest]' are not covered (rule 20)",
                      at: range)
                return
            }
        }
        error("the match does not cover every value of type '\(describe(type))'; add an arm such as '_' (rule 20)",
              at: range)
    }
}
