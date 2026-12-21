import FurcaSyntax

/// The type checker (grammar §4.10 and the rules of §6): the second pass of
/// semantic analysis. It works on the names that the resolver recorded and
/// adds types, targets and constant values to the model.
struct Checker {
    var model: SemanticModel
    let types: TypeSystem
    var diagnostics: DiagnosticEngine
    let file: SourceFile
    let fixnumBits: Int

    /// Where the code being checked runs.
    struct Context {
        enum Kind: Equatable {
            /// A top-level function, a method of a record or enum, or a
            /// constant: pure code (rule 3).
            case pure
            /// A function declared in an actor.
            case actorFunction
            /// A handler; `reply` is the declared reply type.
            case handler(reply: FType?)
            case boot
            case test
        }

        var kind: Kind = .pure
        /// The actor whose handler or function this is.
        var actor: SymbolID? = nil
        /// The type of `self` in a method of a record or enum.
        var recordSelf: FType? = nil
        /// The declared return type of the function or lambda, if any.
        var returnType: FType? = nil
        /// Whether `return` may carry a value.
        var returnsValue = false
        /// The types of the `return` statements, for inference.
        var returns: [FType] = []
        var loopDepth = 0
        /// The closure being checked, whose captured names it cannot
        /// assign (rule 7).
        var closure: NodeID? = nil
        /// Names whose type a test has narrowed (§4.10).
        var narrowed: [SymbolID: FType] = [:]
        /// Whether the code may run after an `await`, in the continuation
        /// actor, where fields are read-only and `become` is an error
        /// (rule 4).
        var awaited = false

        var effectsAllowed: Bool { kind != .pure }
    }

    var context = Context()
    /// Type expressions converted so far; each reports its errors once.
    private var typeCache: [NodeID: FType] = [:]
    /// Functions and constants whose types are being inferred, to detect
    /// recursion (rule 15).
    var inProgress: Set<SymbolID> = []
    /// The selector message that a `send` is checking (rule 6).
    var pendingSelectorMessage: NodeID? = nil
    /// The messages of the last argument match.
    var reportMessages: [(String, SourceRange)] = []

    init(model: SemanticModel, file: SourceFile, fixnumBits: Int, diagnostics: DiagnosticEngine) {
        self.model = model
        self.types = TypeSystem(model: model, file: file)
        self.file = file
        self.fixnumBits = fixnumBits
        self.diagnostics = diagnostics
    }

    // MARK: Diagnostics

    mutating func error(_ message: String, at range: SourceRange) {
        diagnostics.error(message, in: file, at: range.range)
    }

    func describe(_ type: FType) -> String { types.describe(type) }

    /// Reports that a value of type `actual` is used where `expected` is
    /// expected, unless it fits (§4.10, rule 16). Returns whether it fits.
    @discardableResult
    mutating func require(_ actual: FType, fits expected: FType, at range: SourceRange) -> Bool {
        if types.isSubtype(actual, expected) { return true }
        if actual == .any || actual == .optional(.any) {
            error("a value of type 'Any' must be narrowed with 'is' before it is used as '\(describe(expected))'",
                  at: range)
        } else if case .optional(let inner) = actual, types.isSubtype(inner, expected) {
            error("a value of type '\(describe(actual))' may be undef; test it before it is used as '\(describe(expected))'",
                  at: range)
        } else {
            error("cannot use a value of type '\(describe(actual))' where '\(describe(expected))' is expected",
                  at: range)
        }
        return false
    }

    // MARK: Types of declarations

    mutating func type(of expr: TypeExpr) -> FType {
        if let cached = typeCache[expr.id] { return cached }
        var messages: [(String, SourceRange)] = []
        let result = types.type(of: expr) { messages.append(($0, $1)) }
        for (message, range) in messages { error(message, at: range) }
        typeCache[expr.id] = result
        return result
    }

    mutating func type(of named: NamedType) -> FType {
        var messages: [(String, SourceRange)] = []
        let result = types.type(of: named) { messages.append(($0, $1)) }
        if typeCache[named.id] == nil {
            for (message, range) in messages { error(message, at: range) }
            typeCache[named.id] = result
        }
        return result
    }

    /// The type of a parameter or field, which must be written (rule 15).
    mutating func declaredType(of param: Param, what: String) -> FType {
        if let id = model.declared[param.id], let known = model.symbolTypes[id] { return known }
        let result: FType
        if let written = param.type {
            result = type(of: written)
        } else {
            error("the \(what) '\(param.name.name)' needs a type", at: param.name.range)
            result = .error
        }
        if let id = model.declared[param.id] { model.symbolTypes[id] = result }
        return result
    }

    /// The type of a symbol where a name refers to it.
    mutating func symbolType(_ id: SymbolID) -> FType {
        if let known = model.symbolTypes[id] { return known }
        let symbol = model[id]
        let result: FType
        switch (symbol.kind, symbol.decl) {
        case (.parameter, .param(let p)), (.recordField, .param(let p)):
            result = declaredType(of: p, what: symbol.kind == .recordField ? "field" : "parameter")
        case (.stateParam, .param(let p)):
            result = declaredType(of: p, what: "parameter")
        case (.actorField, .field(let f)):
            result = fieldType(f, id: id)
        case (.constant, .decl(let decl)):
            guard case .const(let c) = decl.kind else { return .error }
            result = constantType(c, id: id)
        case (.function, _):
            result = functionType(id)
        case (.importedValue, .importItem(let item)):
            result = item.type.map { type(of: $0) } ?? .any
        case (.module, _):
            result = .any
        case (.local, _):
            // A local is typed where it is declared; without a type here,
            // its declaration had an error.
            result = .error
        default:
            result = .error
        }
        model.symbolTypes[id] = result
        return result
    }

    private mutating func fieldType(_ field: FieldDecl, id: SymbolID) -> FType {
        guard inProgress.insert(id).inserted else {
            error("the field '\(field.name.name)' is used in its own initial value", at: field.name.range)
            return .error
        }
        defer { inProgress.remove(id) }
        let declared = field.type.map { type(of: $0) }
        let saved = context
        context = Context(kind: .actorFunction, actor: model[id].parent)
        let value = checkExpr(field.value, expected: declared)
        context = saved
        model.symbolTypes[id] = declared ?? value
        return declared ?? value
    }

    private mutating func constantType(_ constant: ConstDecl, id: SymbolID) -> FType {
        guard inProgress.insert(id).inserted else {
            error("the constant '\(constant.name.name)' refers to itself", at: constant.name.range)
            return .error
        }
        defer { inProgress.remove(id) }
        let declared = constant.type.map { type(of: $0) }
        let saved = context
        context = Context()
        let value = checkExpr(constant.value, expected: declared)
        context = saved
        model.symbolTypes[id] = declared ?? value
        return declared ?? value
    }

    /// The function type of a function or method. A function without a
    /// return type is checked here to infer it; one that is reached again
    /// while its body is checked calls itself and must declare it (rule 15).
    mutating func functionType(_ id: SymbolID) -> FType {
        if let known = model.symbolTypes[id] { return known }
        guard let fn = fnDecl(of: id) else { return .error }
        let params = fn.params.map { declaredType(of: $0, what: "parameter") }
        if let returnType = fn.returnType {
            let result = FType.function(params, type(of: returnType))
            model.symbolTypes[id] = result
            return result
        }
        guard fn.body != nil else {
            error("the protocol member '\(fn.name.name)' needs a return type", at: fn.name.range)
            return .function(params, .error)
        }
        guard inProgress.insert(id).inserted else {
            error("'\(fn.name.name)' calls itself, so it must declare its return type", at: fn.name.range)
            return .function(params, .error)
        }
        let result = FType.function(params, checkFunctionBody(fn, owner: id))
        inProgress.remove(id)
        model.symbolTypes[id] = result
        return result
    }

    func fnDecl(of id: SymbolID) -> FnDecl? {
        switch model[id].decl {
        case .fn(let fn): return fn
        case .decl(let decl):
            if case .fn(let fn) = decl.kind { return fn }
            return nil
        default: return nil
        }
    }

    /// The context in which the body of a function runs.
    func functionContext(owner: SymbolID) -> Context {
        var ctx = Context()
        if let parent = model[owner].parent {
            switch model[parent].kind {
            case .actorType, .mixin:
                ctx.kind = .actorFunction
                ctx.actor = parent
            case .record, .enumType:
                let params = types.typeParams(of: parent).map { FType.typeParam($0) }
                ctx.recordSelf = .nominal(parent, params)
            case .protocolType:
                ctx.recordSelf = .nominal(parent, types.typeParams(of: parent).map { FType.typeParam($0) })
            default: break
            }
        } else if context.kind != .pure, model[owner].origin == nil, isLocal(owner) {
            // A local function in an actor, a handler, `boot` or `test`.
            ctx.kind = context.kind == .boot || context.kind == .test ? context.kind : .actorFunction
            ctx.actor = context.actor
            ctx.recordSelf = context.recordSelf
        } else if isLocal(owner) {
            ctx.recordSelf = context.recordSelf
        }
        return ctx
    }

    private func isLocal(_ id: SymbolID) -> Bool {
        if case .fn = model[id].decl { return model[id].parent == nil }
        return false
    }

    /// Checks the body of a function and returns its result type: the
    /// declared one, or the one inferred from the body and its returns.
    @discardableResult
    mutating func checkFunctionBody(_ fn: FnDecl, owner: SymbolID) -> FType {
        let saved = context
        context = functionContext(owner: owner)
        context.closure = fn.id
        let declared = fn.returnType.map { type(of: $0) }
        context.returnType = declared
        context.returnsValue = true
        for param in fn.params {
            _ = declaredType(of: param, what: "parameter")
            if let value = param.defaultValue {
                checkExpr(value, expected: model.symbolTypes[model.declared[param.id]!])
            }
        }
        var result: FType = .undef
        switch fn.body {
        case .block(let block): result = checkBlock(block, expected: declared)
        case .expr(let expr): result = checkExpr(expr, expected: declared)
        case nil: result = declared ?? .error
        }
        if let declared {
            if fn.body != nil, case .block = fn.body!, declared != .undef, !blockEndsWithValue(fn.body!) {
                // A block whose last statement is no expression gives undef.
                require(result, fits: declared, at: fn.name.range)
            }
            result = declared
        } else {
            for returned in context.returns { result = types.join(result, returned) }
            if result == .never { result = .undef }
        }
        context = saved
        return result
    }

    private func blockEndsWithValue(_ body: FnBody) -> Bool {
        guard case .block(let block) = body, let last = block.statements.last else { return false }
        switch last.kind {
        case .expr, .return, .abort: return true
        default: return false
        }
    }

    // MARK: Declarations

    mutating func check(_ module: Module) {
        for item in module.items {
            let decl = item.decl
            guard let id = model.declared[decl.id] else {
                checkEntryPoint(decl)
                continue
            }
            switch decl.kind {
            case .const:
                _ = symbolType(id)
            case .typeAlias(let alias):
                _ = type(of: alias.type)
            case .fn(let fn):
                checkTypeParams(fn.typeParams)
                checkFunction(fn, id: id)
            case .record(let record):
                checkTypeParams(record.typeParams)
                for field in record.fields ?? [] {
                    _ = declaredType(of: field, what: "field")
                    if let value = field.defaultValue { checkExpr(value, expected: model.symbolTypes[model.declared[field.id]!]) }
                }
                for conformance in record.conformances { _ = type(of: conformance) }
                for method in record.methods { checkFunction(method, id: model.declared[method.id]!) }
            case .enum(let enumDecl):
                checkTypeParams(enumDecl.typeParams)
                for enumCase in enumDecl.cases {
                    for field in enumCase.fields ?? [] { _ = declaredType(of: field, what: "field") }
                }
                for conformance in enumDecl.conformances { _ = type(of: conformance) }
                for method in enumDecl.methods { checkFunction(method, id: model.declared[method.id]!) }
            case .protocol(let proto):
                checkTypeParams(proto.typeParams)
                for conformance in proto.conformances { _ = type(of: conformance) }
                for member in proto.members {
                    switch member {
                    case .method(let m):
                        let mid = model.declared[m.id]!
                        if m.body == nil { _ = functionType(mid) } else { checkFunction(m, id: mid) }
                    case .handler(let h): checkHandler(h, actor: nil, protocolMember: true)
                    case .event: break
                    }
                }
            case .projection, .mixin:
                break
            case .actor(let actor):
                checkTypeParams(actor.typeParams)
                for param in actor.stateParams ?? [] {
                    let declared = declaredType(of: param, what: "parameter")
                    if let value = param.defaultValue { checkExpr(value, expected: declared) }
                }
                for conformance in actor.conformances { _ = type(of: conformance) }
                checkActorBody(actor.body, actor: id)
            case .boot, .test:
                break
            }
        }
        checkConformances(module)
        evaluateConstants(module)
    }

    mutating func checkFunction(_ fn: FnDecl, id: SymbolID) {
        if fn.returnType != nil || model.symbolTypes[id] == nil {
            _ = functionType(id)
        }
        if fn.returnType != nil { checkFunctionBody(fn, owner: id) }
    }

    mutating func checkActorBody(_ body: ActorBody, actor: SymbolID?) {
        for member in body.members {
            switch member {
            case .field(let f):
                if let id = model.declared[f.id] { _ = symbolType(id) }
            case .method(let m):
                if let id = model.declared[m.id] { checkFunction(m, id: id) }
            case .handler(let h):
                checkHandler(h, actor: actor, protocolMember: false)
            }
        }
    }
}
