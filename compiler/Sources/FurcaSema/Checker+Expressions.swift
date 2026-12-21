import FurcaSyntax

/// A parameter as calls see it: of a function, record, enum case, actor or
/// selector handler.
struct ParamInfo {
    let name: String
    let type: FType
    let hasDefault: Bool
}

extension Checker {
    /// Checks `expr`, against `expected` where one is known, records its
    /// type and returns it.
    @discardableResult
    mutating func checkExpr(_ expr: Expr, expected: FType?) -> FType {
        let type = infer(expr, expected: expected)
        model.types[expr.id] = type
        if let expected { require(type, fits: expected, at: expr.range) }
        return type
    }

    private mutating func infer(_ expr: Expr, expected: FType?) -> FType {
        switch expr.kind {
        case .literal(let literal):
            return checkLiteral(literal, at: expr.range)
        case .name(let name):
            return checkName(expr, name, expected: expected)
        case .self:
            return checkSelf(at: expr.range)
        case .unary(let op, let operand):
            return checkUnary(op, operand, expr: expr)
        case .binary(let op, let left, let right):
            return checkBinary(op, left, right, expr: expr)
        case .is(let value, let type):
            checkExpr(value, expected: nil)
            _ = self.type(of: type)
            return .bool
        case .call(let callee, let args):
            return checkCall(expr, callee: callee, args: args, expected: expected)
        case .member(let target, let name):
            return checkMember(expr, target: target, name: name)
        case .index(let target, let key):
            return checkIndex(target, key)
        case .paren(let inner):
            return checkExpr(inner, expected: expected)
        case .tuple(let elements):
            var expectedElements: [FType]? = nil
            if case .tuple(let types) = expected, types.count == elements.count { expectedElements = types }
            return .tuple(elements.enumerated().map { index, element in
                checkExpr(element, expected: expectedElements?[index])
            })
        case .list(let elements, let rest):
            return checkList(elements, rest: rest, expected: expected)
        case .dict(let entries):
            return checkDict(entries, expected: expected, at: expr.range)
        case .block(let block):
            return checkBlock(block, expected: expected)
        case .if(let condition, let then, let elseBranch):
            return checkIf(condition, then: then, else: elseBranch, expected: expected)
        case .match(let subject, let arms):
            return checkMatch(expr, subject: subject, arms: arms, expected: expected)
        case .lambda(let params, let returnType, let body):
            return checkLambda(expr, params: params, returnType: returnType, body: body, expected: expected)
        case .await(let operand, let failure):
            return checkAwait(expr, operand: operand, failure: failure)
        case .behavior, .error:
            return .error
        }
    }

    // MARK: Leaves

    func isIntegerLiteral(_ expr: Expr) -> Bool {
        if case .literal(.integer) = expr.kind { return true }
        return false
    }

    mutating func checkLiteral(_ literal: Literal, at range: SourceRange) -> FType {
        switch literal {
        case .integer(let magnitude, let negative):
            checkFixnum(magnitude, negative: negative, at: range)
            return .fixnum
        case .character(let scalar):
            checkFixnum(UInt64(scalar.value), negative: false, at: range)
            return .fixnum
        case .string: return .string
        case .symbol: return .symbol
        case .bool: return .bool
        case .nil: return .list(.never)
        case .undef: return .undef
        }
    }

    private mutating func checkSelf(at range: SourceRange) -> FType {
        if let recordSelf = context.recordSelf { return recordSelf }
        guard let actor = context.actor else {
            error("'self' is used only in methods and actors", at: range)
            return .error
        }
        requireEffects("the use of 'self' as a capability", at: range)
        return .nominal(actor, types.typeParams(of: actor).map { .typeParam($0) })
    }

    /// Rule 3: effects belong to actors, `boot` and `test`.
    mutating func requireEffects(_ what: String, at range: SourceRange) {
        guard !context.effectsAllowed else { return }
        error("\(what) is an effect; effects are allowed only in actors, 'boot' and 'test'", at: range)
    }

    private mutating func checkName(_ expr: Expr, _ name: Ident, expected: FType?) -> FType {
        guard let ids = model.references[expr.id], let first = ids.first else { return .error }
        if ids.count > 1 {
            // An overload set used as a value: the expected type picks one.
            if case .function = expected {
                for id in ids where types.isSubtype(symbolType(id), expected!) {
                    model.targets[expr.id] = id
                    return symbolType(id)
                }
            }
            error("'\(name.name)' is overloaded; call it, or give the type of the function that is meant", at: name.range)
            return .error
        }
        model.targets[expr.id] = first
        let symbol = model[first]
        switch symbol.kind {
        case .parameter, .local, .stateParam, .actorField, .recordField:
            if let narrowed = context.narrowed[first] { return narrowed }
            return symbolType(first)
        case .function:
            if !types.typeParams(of: first).isEmpty {
                error("the generic function '\(name.name)' is called, not used as a value", at: name.range)
                return .error
            }
            return symbolType(first)
        case .constant, .importedValue:
            return symbolType(first)
        case .record, .actorType, .enumCase:
            guard let (params, result) = constructor(first, typeArgs: nil) else { return .error }
            if case .enumCase = symbol.kind, symbol.decl.map(caseHasFields) == false { return caseValueType(result) }
            if params.isEmpty, case .record = symbol.kind, !recordHasFieldList(first) { return result }
            return .function(params.map(\.type), result)
        case .module:
            error("the module '\(name.name)' is not a value; use one of its names, as in '\(name.name).name'", at: name.range)
            return .error
        default:
            error("'\(name.name)' is a type, not a value", at: name.range)
            return .error
        }
    }

    private func caseHasFields(_ decl: SymbolDecl) -> Bool {
        if case .enumCase(let c) = decl { return c.fields != nil }
        return false
    }

    private func recordHasFieldList(_ id: SymbolID) -> Bool {
        if case .decl(let decl) = model[id].decl, case .record(let r) = decl.kind { return r.fields != nil }
        return true
    }

    /// The parameters and result of a record, enum case or actor used as a
    /// constructor; the type arguments are those of the declaration's own
    /// type parameters unless given.
    /// The type of a case without fields, `Empty` of `Map<V>`: `Map<Never>`,
    /// which fits every `Map<T>` (§4.10).
    func caseValueType(_ type: FType) -> FType {
        guard case .nominal(let owner, let args) = type else { return type }
        return .nominal(owner, args.map { _ in .never })
    }

    mutating func constructor(_ id: SymbolID, typeArgs: [FType]?) -> ([ParamInfo], FType)? {
        let symbol = model[id]
        let owner = symbol.kind == .enumCase ? symbol.parent! : id
        let params = types.typeParams(of: owner)
        let args = typeArgs ?? params.map { FType.typeParam($0) }
        let map = Dictionary(uniqueKeysWithValues: zip(params, args))
        let fields: [Param]
        let result: FType
        switch (symbol.kind, symbol.decl) {
        case (.record, .decl(let decl)):
            guard case .record(let r) = decl.kind else { return nil }
            fields = r.fields ?? []
            result = .nominal(id, args)
        case (.enumCase, .enumCase(let c)):
            fields = c.fields ?? []
            result = .nominal(owner, args)
        case (.actorType, .decl(let decl)):
            guard case .actor(let a) = decl.kind else { return nil }
            fields = a.stateParams ?? []
            result = .behavior(.nominal(id, args))
        default:
            return nil
        }
        let infos = fields.map { field in
            ParamInfo(name: field.name.name,
                      type: types.substitute(declaredType(of: field, what: symbol.kind == .actorType ? "parameter" : "field"), map),
                      hasDefault: field.defaultValue != nil)
        }
        return (infos, result)
    }

    // MARK: Operators

    private mutating func checkUnary(_ op: UnaryOperator, _ operand: Expr, expr: Expr) -> FType {
        switch op {
        case .negate where isIntegerLiteral(operand):
            // `-n` is one literal: the width check sees its sign (rule 10).
            guard case .literal(.integer(let magnitude, let negative)) = operand.kind else { return .fixnum }
            checkFixnum(magnitude, negative: !negative, at: expr.range)
            model.types[operand.id] = .fixnum
            return .fixnum
        case .negate, .complement:
            checkExpr(operand, expected: .fixnum)
            return .fixnum
        case .not:
            checkExpr(operand, expected: .bool)
            return .bool
        case .create:
            requireEffects("'create'", at: expr.range)
            let behavior = checkExpr(operand, expected: nil)
            switch behavior {
            case .behavior(let p): return p
            case .error: return .error
            default:
                error("'create' takes a behavior value, such as 'Counter(0)', not a value of type '\(describe(behavior))'",
                      at: operand.range)
                return .error
            }
        }
    }

    private mutating func checkBinary(_ op: Operator, _ left: Expr, _ right: Expr, expr: Expr) -> FType {
        switch op {
        case .plus, .minus, .star, .slash, .percent, .ampersand, .bar, .caret,
             .shiftLeft, .shiftRight, .shiftRightUnsigned:
            checkExpr(left, expected: .fixnum)
            checkExpr(right, expected: .fixnum)
            return .fixnum
        case .less, .lessEqual, .greater, .greaterEqual:
            checkExpr(left, expected: .fixnum)
            checkExpr(right, expected: .fixnum)
            return .bool
        case .equal, .notEqual:
            let a = checkExpr(left, expected: nil)
            let b = checkExpr(right, expected: nil)
            if a != .error, b != .error, !canMatch(a, b) {
                error("a value of type '\(describe(a))' is never equal to a value of type '\(describe(b))'", at: expr.range)
            }
            return .bool
        case .and, .or:
            let a = checkExpr(left, expected: nil)
            let b = checkExpr(right, expected: nil)
            return types.join(a, b)
        case .pipe:
            return checkPipe(left, right, expr: expr)
        default:
            return .error
        }
    }

    /// `x |> f(a)` is `f(x, a)` and `x |> f` is `f(x)` (§4.8).
    private mutating func checkPipe(_ value: Expr, _ target: Expr, expr: Expr) -> FType {
        let argument = Argument(range: value.range, label: nil, value: value)
        switch target.kind {
        case .call(let callee, let args):
            let type = checkCall(target, callee: callee, args: [argument] + args, expected: nil)
            model.types[target.id] = type
            return type
        default:
            return checkCall(expr, callee: target, args: [argument], expected: nil)
        }
    }

    // MARK: Member access and indexing

    /// The symbol that a static member such as `Shape.Circle`, `Cell.read`
    /// or `std.name` denotes, when `target` names a type or a module.
    mutating func staticMember(target: Expr, name: Ident) -> (owner: SymbolID, members: [SymbolID])? {
        guard case .name = target.kind, let ids = model.references[target.id], ids.count == 1 else { return nil }
        let owner = ids[0]
        switch model[owner].kind {
        case .enumType, .protocolType, .module, .actorType, .record:
            return (owner, model.members(of: owner, named: name.name))
        default:
            return nil
        }
    }

    private mutating func checkMember(_ expr: Expr, target: Expr, name: Ident) -> FType {
        if let (owner, members) = staticMember(target: target, name: name) {
            model.targets[target.id] = owner
            switch model[owner].kind {
            case .module:
                guard let member = members.first else {
                    if model.members[owner] == nil { return .any }  // a module in another language
                    error("the module '\(model[owner].name)' exports no '\(name.name)'", at: name.range)
                    return .error
                }
                model.targets[expr.id] = member
                return symbolType(member)
            case .enumType:
                guard let member = members.first(where: { model[$0].kind == .enumCase }) else {
                    error("the enum '\(model[owner].name)' has no case '\(name.name)'", at: name.range)
                    return .error
                }
                model.targets[expr.id] = member
                guard let (params, result) = constructor(member, typeArgs: nil) else { return .error }
                return model[member].decl.map(caseHasFields) == true ? .function(params.map(\.type), result)
                    : caseValueType(result)
            case .protocolType, .actorType:
                // `Cell.read`: the tag of a member (§4.4).
                guard let member = tagMember(of: owner, named: name.name) else {
                    error("'\(model[owner].name)' has no handler or event '\(name.name)'", at: name.range)
                    return .error
                }
                model.targets[expr.id] = member
                return .fixnum
            default:
                error("'\(model[owner].name)' has no member '\(name.name)'", at: name.range)
                return .error
            }
        }
        let targetType = checkExpr(target, expected: nil)
        switch targetType {
        case .error:
            return .error
        case .any:
            _ = require(.any, fits: .actor, at: target.range)
            return .error
        case .nominal(let owner, let args) where model[owner].kind == .record:
            guard let field = model.members(of: owner, named: name.name).first(where: { model[$0].kind == .recordField }) else {
                if !model.members(of: owner, named: name.name).isEmpty {
                    error("the method '\(name.name)' is called with '(…)'", at: name.range)
                } else {
                    error("the record '\(model[owner].name)' has no field '\(name.name)'", at: name.range)
                }
                return .error
            }
            model.targets[expr.id] = field
            let map = Dictionary(uniqueKeysWithValues: zip(types.typeParams(of: owner), args))
            return types.substitute(symbolType(field), map)
        default:
            if isCapabilityType(targetType) {
                error("'\(name.name)' of an actor is a selector message: send it with 'send \(name.name)(…)'", at: name.range)
            } else if case .nominal = targetType, !methods(of: targetType, named: name.name).isEmpty {
                error("the method '\(name.name)' is called with '(…)'", at: name.range)
            } else {
                error("a value of type '\(describe(targetType))' has no member '\(name.name)'", at: name.range)
            }
            return .error
        }
    }

    /// The handler or event of a protocol or actor that `Owner.name` names.
    func tagMember(of owner: SymbolID, named name: String) -> SymbolID? {
        var visited: Set<SymbolID> = []
        var queue = [owner]
        while let current = queue.first {
            queue.removeFirst()
            guard visited.insert(current).inserted else { continue }
            if let found = model.members(of: current, named: name).first(where: {
                model[$0].kind == .handler || model[$0].kind == .event
            }) { return found }
            for case .nominal(let id, _) in types.declaredSupertypes(of: current) { queue.append(id) }
        }
        return nil
    }

    func isCapabilityType(_ type: FType) -> Bool {
        switch type {
        case .actor, .requestor, .service: return true
        case .nominal(let id, _): return types.isCapability(id)
        default: return false
        }
    }

    private mutating func checkIndex(_ target: Expr, _ key: Expr) -> FType {
        let targetType = checkExpr(target, expected: nil)
        switch targetType {
        case .dict(let keyType, let valueType):
            checkExpr(key, expected: keyType)
            return .optionalOf(valueType)
        case .list(let element):
            checkExpr(key, expected: .fixnum)
            return element == .never ? .error : element
        case .error:
            checkExpr(key, expected: nil)
            return .error
        case .any:
            checkExpr(key, expected: nil)
            _ = require(.any, fits: .list(.any), at: target.range)
            return .error
        default:
            checkExpr(key, expected: nil)
            error("a value of type '\(describe(targetType))' cannot be indexed; only lists and dicts can", at: target.range)
            return .error
        }
    }

    // MARK: Collections

    private mutating func checkList(_ elements: [Expr], rest: Expr?, expected: FType?) -> FType {
        var elementExpected: FType? = nil
        if case .list(let element) = expected?.unwrapped { elementExpected = element }
        var element: FType = .never
        for item in elements {
            element = types.join(element, checkExpr(item, expected: elementExpected))
        }
        if let rest {
            let restType = checkExpr(rest, expected: elementExpected.map { .list($0) })
            switch restType {
            case .list(let more): element = types.join(element, more)
            case .error: break
            default:
                if elementExpected == nil {
                    error("the rest of a list after '...' is a list, not a value of type '\(describe(restType))'", at: rest.range)
                }
            }
        }
        // The elements that do not fit the expected type are reported.
        return .list(elementExpected ?? element)
    }

    private mutating func checkDict(_ entries: [DictEntry], expected: FType?, at range: SourceRange) -> FType {
        var keyExpected: FType? = nil
        var valueExpected: FType? = nil
        if case .dict(let k, let v) = expected?.unwrapped {
            keyExpected = k
            valueExpected = v
        }
        if entries.isEmpty {
            return .dict(keyExpected ?? .never, valueExpected ?? .never)
        }
        var key: FType = .never
        var value: FType = .never
        for entry in entries {
            key = types.join(key, checkExpr(entry.key, expected: keyExpected))
            value = types.join(value, checkExpr(entry.value, expected: valueExpected))
        }
        return .dict(keyExpected ?? key, valueExpected ?? value)
    }

    // MARK: if and lambdas

    private mutating func checkIf(_ condition: Condition, then: Block, else elseBranch: Expr?, expected: FType?) -> FType {
        let saved = context
        let narrowing = checkCondition(condition)
        for (symbol, type) in narrowing.whenTrue { context.narrowed[symbol] = type }
        let branchExpected = elseBranch == nil ? expected?.unwrapped : expected
        let thenType = checkBlock(then, expected: branchExpected)
        let returns = context.returns
        context = saved
        context.returns = returns
        guard let elseBranch else { return .optionalOf(thenType == .never ? .undef : thenType) }
        for (symbol, type) in narrowing.whenFalse { context.narrowed[symbol] = type }
        let elseType = checkExpr(elseBranch, expected: expected)
        let elseReturns = context.returns
        context = saved
        context.returns = elseReturns
        return types.join(thenType, elseType)
    }

    private mutating func checkLambda(_ expr: Expr, params: [Param], returnType: TypeExpr?, body: FnBody,
                                      expected: FType?) -> FType {
        var expectedParams: [FType]? = nil
        var expectedResult: FType? = nil
        if case .function(let ps, let r) = expected?.unwrapped, ps.count == params.count {
            expectedParams = ps
            // `Any` asks nothing of the body, which keeps its own type.
            expectedResult = r == .any ? nil : r
        }
        var paramTypes: [FType] = []
        for (index, param) in params.enumerated() {
            let type: FType
            if let written = param.type {
                type = self.type(of: written)
            } else if let given = expectedParams?[index] {
                type = given
            } else {
                error("the type of the lambda parameter '\(param.name.name)' is not known here; write it", at: param.name.range)
                type = .error
            }
            paramTypes.append(type)
            if let id = model.declared[param.id] { model.symbolTypes[id] = type }
        }
        let declared = returnType.map { self.type(of: $0) }
        let saved = context
        context.returns = []
        context.returnType = declared ?? expectedResult
        context.returnsValue = true
        context.loopDepth = 0
        context.closure = expr.id
        var result: FType
        switch body {
        case .block(let block): result = checkBlock(block, expected: declared ?? expectedResult)
        case .expr(let value): result = checkExpr(value, expected: declared ?? expectedResult)
        }
        for returned in context.returns { result = types.join(result, returned) }
        context = saved
        return .function(paramTypes, declared ?? (result == .never ? .undef : result))
    }
}
