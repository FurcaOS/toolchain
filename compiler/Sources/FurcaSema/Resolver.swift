import FurcaSyntax

/// The interface of a compiled Furca module that the module being compiled
/// imports (object format §5.7): its declarations, parsed from the
/// interface text with bodies left out. Each module is parsed with a node
/// ID base of its own (`Parser.parse(_:nodeIDBase:diagnostics:)`), because
/// the side tables of the model hold the nodes of all of them.
public struct ImportedModule: Sendable {
    public let name: String
    public let module: Module
    public let file: SourceFile

    public init(name: String, module: Module, file: SourceFile) {
        self.name = name
        self.module = module
        self.file = file
    }
}

/// The first pass of semantic analysis: it declares every name in its
/// scope and resolves every use of a name, recording both in the side
/// tables of the `SemanticModel`. It enforces grammar §6 rules 1, 8 and 9.
struct Resolver {
    var model: SemanticModel
    var diagnostics: DiagnosticEngine
    var file: SourceFile
    let importedModules: [String: ImportedModule]

    /// The scopes from the prelude outwards in; each maps a name to its
    /// symbols, several for an overload set of functions.
    private var scopes: [[String: [SymbolID]]] = []
    private struct Boundary { let node: NodeID; let scopeDepth: Int }
    /// The closures being resolved: lambdas, behavior expressions and
    /// local functions.
    private var boundaries: [Boundary] = []
    private var origin: String? = nil
    /// The exports of the imported modules resolved so far.
    private var interfaces: [String: [String: [SymbolID]]] = [:]
    private var interfacesInProgress: Set<String> = []

    init(file: SourceFile, importedModules: [String: ImportedModule], diagnostics: DiagnosticEngine) {
        self.file = file
        self.importedModules = importedModules
        self.diagnostics = diagnostics
        var model = SemanticModel()
        _ = Prelude.install(into: &model)
        self.model = model
    }

    // MARK: Scopes

    private mutating func push() { scopes.append([:]) }
    private mutating func pop() { scopes.removeLast() }

    private func lookup(_ name: String) -> (ids: [SymbolID], depth: Int)? {
        for depth in scopes.indices.reversed() {
            if let ids = scopes[depth][name], !ids.isEmpty { return (ids, depth) }
        }
        return nil
    }

    /// Declares `name` in the innermost scope (grammar §6 rule 9: once per
    /// scope; functions of the same name form an overload set).
    @discardableResult
    mutating func declare(_ name: Ident, _ kind: SymbolKind, node: NodeID, decl: SymbolDecl,
                          parent: SymbolID? = nil, isMutable: Bool = false, inScope: Bool = true) -> SymbolID {
        checkCase(name, kind)
        let id = model.add(name: name.name, kind: kind, range: name.range, decl: decl, parent: parent,
                           isMutable: isMutable, origin: origin)
        model.declared[node] = id
        if inScope { enter(name, id) }
        return id
    }

    /// Puts a declared symbol into the innermost scope.
    private mutating func enter(_ name: Ident, _ id: SymbolID) {
        let existing = scopes[scopes.count - 1][name.name] ?? []
        if let first = existing.first {
            let overloads = model[first].kind == .function && model[id].kind == .function
            if !overloads {
                diagnostics.error("'\(name.name)' is declared twice in this scope", in: file, at: name.range.range)
                if let range = model[first].range, model[first].origin == origin {
                    diagnostics.note("the first declaration of '\(name.name)' is here", in: file, at: range.range)
                }
                return
            }
        }
        scopes[scopes.count - 1][name.name] = existing + [id]
    }

    /// Records the symbols that `name` refers to, and the captures of the
    /// closures between the use and the declaration.
    @discardableResult
    mutating func resolve(_ name: Ident, at node: NodeID, wantType: Bool = false) -> [SymbolID] {
        guard let (ids, depth) = lookup(name.name) else {
            let what = wantType ? "type" : "name"
            diagnostics.error("cannot find the \(what) '\(name.name)' in scope", in: file, at: name.range.range)
            return []
        }
        if wantType && !model[ids[0]].kind.isType {
            diagnostics.error("'\(name.name)' is not a type", in: file, at: name.range.range)
            return []
        }
        model.references[node] = ids
        if ids.count == 1 && model[ids[0]].kind.isCapturable {
            for boundary in boundaries where boundary.scopeDepth > depth {
                if !(model.captures[boundary.node] ?? []).contains(ids[0]) {
                    model.captures[boundary.node, default: []].append(ids[0])
                }
            }
        }
        return ids
    }

    private mutating func withBoundary(_ node: NodeID, _ body: (inout Resolver) -> Void) {
        boundaries.append(Boundary(node: node, scopeDepth: scopes.count))
        model.captures[node] = model.captures[node] ?? []
        body(&self)
        boundaries.removeLast()
    }

    // MARK: Rule 1

    private func isQuoted(_ name: Ident) -> Bool {
        let start = name.range.start
        return start < file.scalars.count && file.scalars[start] == "`"
    }

    private mutating func checkCase(_ name: Ident, _ kind: SymbolKind) {
        guard origin == nil, !isQuoted(name), let first = name.name.unicodeScalars.first else { return }
        let isUpper = ("A"..."Z").contains(first)
        let what: String
        let upper: Bool
        switch kind {
        case .record: (what, upper) = ("record", true)
        case .enumType: (what, upper) = ("enum", true)
        case .enumCase: (what, upper) = ("enum case", true)
        case .protocolType, .projection: (what, upper) = ("protocol", true)
        case .actorType: (what, upper) = ("actor", true)
        case .mixin: (what, upper) = ("mixin", true)
        case .typeAlias: (what, upper) = ("type", true)
        case .typeParam: (what, upper) = ("type parameter", true)
        case .function: (what, upper) = ("function", false)
        case .parameter, .stateParam: (what, upper) = ("parameter", false)
        case .local: (what, upper) = ("variable", false)
        case .recordField, .actorField: (what, upper) = ("field", false)
        case .handler: (what, upper) = ("selector", false)
        case .event: (what, upper) = ("event", false)
        case .module: (what, upper) = ("module", false)
        default: return
        }
        guard isUpper != upper else { return }
        let article = "aeiou".contains(what.first!) ? "an" : "a"
        let message = upper
            ? "\(article) \(what) name must be an UpperId, starting with an uppercase letter"
            : "\(article) \(what) name must be a LowerId, starting with a lowercase letter or '_'"
        diagnostics.error(message, in: file, at: name.range.range)
    }

    // MARK: Modules

    /// Resolves the module being compiled.
    mutating func resolveModule(_ module: Module) {
        scopes = [model.prelude.mapValues { [$0] }]
        push()
        for importDecl in module.imports { resolveImport(importDecl) }
        let symbols = declareTopLevel(module)
        model.topLevel = scopes[1]
        resolveBodies(module, symbols: symbols)
    }

    /// The exports of an imported Furca module, resolved on first use.
    private mutating func exports(of name: String, at range: SourceRange) -> [String: [SymbolID]]? {
        if let known = interfaces[name] { return known }
        guard let imported = importedModules[name] else {
            diagnostics.error("cannot find the module '\(name)' on the import search path", in: file, at: range.range)
            return nil
        }
        guard !interfacesInProgress.contains(name) else {
            diagnostics.error("the module '\(name)' imports itself", in: file, at: range.range)
            return nil
        }
        interfacesInProgress.insert(name)
        let saved = (scopes, boundaries, origin, file)
        scopes = [model.prelude.mapValues { [$0] }]
        boundaries = []
        origin = name
        file = imported.file
        push()
        for importDecl in imported.module.imports { resolveImport(importDecl) }
        let symbols = declareTopLevel(imported.module)
        resolveBodies(imported.module, symbols: symbols)
        var exported: [String: [SymbolID]] = [:]
        for (item, symbol) in zip(imported.module.items, symbols) where item.isExported {
            if let symbol { exported[model[symbol].name, default: []].append(symbol) }
        }
        (scopes, boundaries, origin, file) = saved
        interfacesInProgress.remove(name)
        interfaces[name] = exported
        return exported
    }

    private func dotted(_ path: PackagePath) -> String {
        path.segments.map(\.name).joined(separator: ".")
    }

    private mutating func resolveImport(_ importDecl: ImportDecl) {
        switch importDecl.kind {
        case .module(let local, let from):
            let id = declare(local, .module, node: importDecl.id, decl: .importDecl(importDecl))
            if case .package(let path) = from, let exports = exports(of: dotted(path), at: path.range) {
                model.members[id] = exports
            }
        case .package(let path):
            guard let last = path.segments.last else { return }
            let id = declare(last, .module, node: importDecl.id, decl: .importDecl(importDecl))
            if let exports = exports(of: dotted(path), at: path.range) {
                model.members[id] = exports
            }
        case .items(let items, let from):
            switch from {
            case .string:
                for item in items {
                    if let type = item.type { resolveType(type) }
                    declare(item.alias ?? item.name, .importedValue, node: item.id, decl: .importItem(item))
                }
            case .package(let path):
                let exports = exports(of: dotted(path), at: path.range)
                for item in items {
                    if let type = item.type { resolveType(type) }
                    guard let exports else { continue }
                    guard let ids = exports[item.name.name] else {
                        diagnostics.error("the module '\(dotted(path))' exports no '\(item.name.name)'",
                                          in: file, at: item.name.range.range)
                        continue
                    }
                    model.references[item.id] = ids
                    for id in ids { enter(item.alias ?? item.name, id) }
                }
            }
        }
    }

    /// Declares the top-level names first, so that declarations may refer
    /// to each other in any order. Returns the symbol of each item.
    private mutating func declareTopLevel(_ module: Module) -> [SymbolID?] {
        module.items.map { item in
            let decl = item.decl
            let symbol: SymbolID?
            switch decl.kind {
            case .const(let c): symbol = declare(c.name, .constant, node: decl.id, decl: .decl(decl))
            case .typeAlias(let t): symbol = declare(t.name, .typeAlias, node: decl.id, decl: .decl(decl))
            case .fn(let f):
                symbol = declare(f.name, .function, node: decl.id, decl: .decl(decl))
                model.declared[f.id] = symbol
            case .record(let r):
                let id = declare(r.name, .record, node: decl.id, decl: .decl(decl))
                for field in r.fields ?? [] {
                    declare(field.name, .recordField, node: field.id, decl: .param(field), parent: id, inScope: false)
                }
                for method in r.methods {
                    declare(method.name, .function, node: method.id, decl: .fn(method), parent: id, inScope: false)
                }
                symbol = id
            case .enum(let e):
                let id = declare(e.name, .enumType, node: decl.id, decl: .decl(decl))
                for enumCase in e.cases {
                    declare(enumCase.name, .enumCase, node: enumCase.id, decl: .enumCase(enumCase), parent: id,
                            inScope: false)
                }
                for method in e.methods {
                    declare(method.name, .function, node: method.id, decl: .fn(method), parent: id, inScope: false)
                }
                symbol = id
            case .protocol(let p):
                let id = declare(p.name, .protocolType, node: decl.id, decl: .decl(decl))
                for member in p.members {
                    switch member {
                    case .method(let m):
                        declare(m.name, .function, node: m.id, decl: .fn(m), parent: id, inScope: false)
                    case .handler(let h):
                        if case .selector(let name, _, _) = h.head {
                            declare(name, .handler, node: h.id, decl: .handler(h), parent: id, inScope: false)
                        }
                    case .event(let e):
                        declare(e.name, .event, node: e.id, decl: .event(e), parent: id, inScope: false)
                    }
                }
                symbol = id
            case .projection(let p): symbol = declare(p.name, .projection, node: decl.id, decl: .decl(decl))
            case .actor(let a):
                let id = declare(a.name, .actorType, node: decl.id, decl: .decl(decl))
                for param in a.stateParams ?? [] {
                    declare(param.name, .stateParam, node: param.id, decl: .param(param), parent: id,
                            isMutable: param.binding == .var, inScope: false)
                }
                declareMembers(of: a.body, owner: id)
                symbol = id
            case .mixin(let m):
                let id = declare(m.name, .mixin, node: decl.id, decl: .decl(decl))
                declareMembers(of: m.body, owner: id)
                symbol = id
            case .boot, .test:
                symbol = nil
            }
            if item.isExported, let symbol { model.setExported(symbol) }
            return symbol
        }
    }

    private mutating func declareMembers(of body: ActorBody, owner: SymbolID?) {
        for member in body.members {
            switch member {
            case .field(let f):
                declare(f.name, .actorField, node: f.id, decl: .field(f), parent: owner, isMutable: f.isVar,
                        inScope: owner == nil)
            case .method(let m):
                declare(m.name, .function, node: m.id, decl: .fn(m), parent: owner, inScope: owner == nil)
            case .handler(let h):
                if case .selector(let name, _, _) = h.head {
                    declare(name, .handler, node: h.id, decl: .handler(h), parent: owner, inScope: false)
                }
            }
        }
    }

    /// Enters the members of `owner` of the given kinds into a new scope.
    private mutating func pushMembers(of owner: SymbolID, kinds: Set<SymbolKind>) {
        push()
        for id in model.memberOrder[owner] ?? [] where kinds.contains(model[id].kind) {
            scopes[scopes.count - 1][model[id].name, default: []].append(id)
        }
    }

    private mutating func resolveBodies(_ module: Module, symbols: [SymbolID?]) {
        for (item, symbol) in zip(module.items, symbols) {
            let decl = item.decl
            switch decl.kind {
            case .const(let c):
                if let type = c.type { resolveType(type) }
                resolveExpr(c.value)
            case .typeAlias(let t):
                push()
                declareTypeParams(t.typeParams)
                resolveType(t.type)
                pop()
            case .fn(let f):
                resolveFunction(f)
            case .record(let r):
                push()
                declareTypeParams(r.typeParams)
                for field in r.fields ?? [] { resolveParamParts(field) }
                for type in r.conformances { resolveNamedType(type) }
                pushMembers(of: symbol!, kinds: [.recordField, .function])
                for method in r.methods { resolveFunction(method) }
                pop()
                pop()
            case .enum(let e):
                push()
                declareTypeParams(e.typeParams)
                for enumCase in e.cases { for field in enumCase.fields ?? [] { resolveParamParts(field) } }
                for type in e.conformances { resolveNamedType(type) }
                pushMembers(of: symbol!, kinds: [.enumCase, .function])
                for method in e.methods { resolveFunction(method) }
                pop()
                pop()
            case .protocol(let p):
                push()
                declareTypeParams(p.typeParams)
                for type in p.conformances { resolveNamedType(type) }
                pushMembers(of: symbol!, kinds: [.function])
                for member in p.members {
                    switch member {
                    case .method(let m): resolveFunction(m)
                    case .handler(let h): resolveHandler(h)
                    case .event(let e):
                        push()
                        for param in e.params { resolveParam(param) }
                        pop()
                    }
                }
                pop()
                pop()
            case .projection(let p):
                push()
                declareTypeParams(p.typeParams)
                resolveNamedType(p.base)
                pop()
            case .actor(let a):
                push()
                declareTypeParams(a.typeParams)
                for param in a.stateParams ?? [] { resolveParamParts(param) }
                for type in a.conformances + a.mixins { resolveNamedType(type) }
                pushMembers(of: symbol!, kinds: [.stateParam, .actorField, .function])
                // The fields and functions of the mixins (grammar §4.5);
                // the actor's own definitions replace theirs.
                for mixin in a.mixins {
                    guard let id = model.references[mixin.id]?.first, model[id].kind == .mixin else { continue }
                    for member in model.memberOrder[id] ?? [] where [.actorField, .function].contains(model[member].kind) {
                        if scopes[scopes.count - 1][model[member].name] == nil {
                            scopes[scopes.count - 1][model[member].name] = [member]
                        }
                    }
                }
                resolveActorBody(a.body)
                pop()
                pop()
            case .mixin(let m):
                push()
                declareTypeParams(m.typeParams)
                for type in m.conformances { resolveNamedType(type) }
                pushMembers(of: symbol!, kinds: [.actorField, .function])
                resolveActorBody(m.body)
                pop()
                pop()
            case .boot(let b):
                push()
                declarePattern(b.parameter)
                resolveBlock(b.body)
                pop()
            case .test(let t):
                push()
                if let parameter = t.parameter { declarePattern(parameter) }
                resolveBlock(t.body)
                pop()
            }
        }
    }

    private mutating func declareTypeParams(_ params: [TypeParam]) {
        for param in params {
            declare(param.name, .typeParam, node: param.id, decl: .typeParam(param))
        }
        for param in params {
            for bound in param.bounds { resolveNamedType(bound) }
        }
    }

    // MARK: Functions, actors and handlers

    /// The type and default value of a field or parameter, which are
    /// resolved outside the scope of the parameters.
    private mutating func resolveParamParts(_ param: Param) {
        if let type = param.type { resolveType(type) }
        if let value = param.defaultValue { resolveExpr(value) }
    }

    private mutating func resolveParam(_ param: Param) {
        resolveParamParts(param)
        declare(param.name, .parameter, node: param.id, decl: .param(param))
    }

    private mutating func resolveFunction(_ fn: FnDecl) {
        withBoundary(fn.id) { r in
            r.push()
            r.declareTypeParams(fn.typeParams)
            for param in fn.params { r.resolveParam(param) }
            if let type = fn.returnType { r.resolveType(type) }
            switch fn.body {
            case .block(let block): r.resolveBlock(block)
            case .expr(let expr): r.resolveExpr(expr)
            case nil: break
            }
            r.pop()
        }
    }

    /// The members of an actor body; its fields and methods are in scope
    /// already, or are declared here for a behavior expression.
    private mutating func resolveActorBody(_ body: ActorBody) {
        for member in body.members {
            switch member {
            case .field(let f):
                if let type = f.type { resolveType(type) }
                resolveExpr(f.value)
            case .method(let m): resolveFunction(m)
            case .handler(let h): resolveHandler(h)
            }
        }
    }

    private mutating func resolveHandler(_ handler: Handler) {
        push()
        switch handler.head {
        case .selector(_, let params, let returnType):
            for param in params { resolveParam(param) }
            if let type = returnType { resolveType(type) }
        case .event(let source, _, let params):
            resolve(source, at: handler.id)
            for param in params { resolveParam(param) }
        case .pattern(let pattern):
            declarePattern(pattern)
        }
        if let guardExpr = handler.guardExpr { resolveExpr(guardExpr) }
        if let body = handler.body { resolveBlock(body) }
        pop()
    }

    // MARK: Types

    mutating func resolveType(_ type: TypeExpr) {
        switch type.kind {
        case .named(let named): resolveNamedType(named)
        case .function(let params, let result):
            for param in params { resolveType(param) }
            resolveType(result)
        case .optional(let inner), .list(let inner): resolveType(inner)
        case .tuple(let elements): for element in elements { resolveType(element) }
        case .dict(let key, let value):
            resolveType(key)
            resolveType(value)
        case .error: break
        }
    }

    mutating func resolveNamedType(_ named: NamedType) {
        for arg in named.args { resolveType(arg) }
        guard let first = named.modulePath.first else {
            resolve(named.name, at: named.id, wantType: true)
            return
        }
        // `module.Name`: a name of an imported Furca module, or `Any` when
        // the module is in another language (grammar §4.1).
        guard let (ids, _) = lookup(first.name) else {
            diagnostics.error("cannot find the module '\(first.name)' in scope", in: file, at: first.range.range)
            return
        }
        guard let module = ids.first, model[module].kind == .module else {
            diagnostics.error("'\(first.name)' is not a module", in: file, at: first.range.range)
            return
        }
        guard named.modulePath.count == 1, let exports = model.members[module] else { return }
        guard let found = exports[named.name.name], model[found[0]].kind.isType else {
            diagnostics.error("the module '\(first.name)' exports no type '\(named.name.name)'",
                              in: file, at: named.name.range.range)
            return
        }
        model.references[named.id] = found
    }

    // MARK: Statements

    mutating func resolveBlock(_ block: Block) {
        push()
        for statement in block.statements { resolveStatement(statement) }
        pop()
    }

    private mutating func resolveStatement(_ statement: Stmt) {
        switch statement.kind {
        case .let(let pattern, let type, let value):
            resolveExpr(value)
            if let type { resolveType(type) }
            declarePattern(pattern)
        case .var(let name, let type, let value):
            resolveExpr(value)
            if let type { resolveType(type) }
            declare(name, .local, node: statement.id, decl: .stmt(statement), isMutable: true)
        case .assign(let target, _, let value):
            resolve(target, at: statement.id)
            resolveExpr(value)
        case .expr(let expr), .become(let expr), .assert(let expr):
            resolveExpr(expr)
        case .return(let expr), .abort(let expr):
            if let expr { resolveExpr(expr) }
        case .break, .continue:
            break
        case .send(let message, let to, let via):
            resolveExpr(message)
            if let to { resolveExpr(to) }
            if let via { resolveExpr(via) }
        case .emit(_, let args):
            for arg in args { resolveExpr(arg.value) }
        case .while(let condition, let body):
            push()
            resolveCondition(condition)
            resolveBlock(body)
            pop()
        case .for(let pattern, let sequence, let body):
            resolveExpr(sequence)
            push()
            declarePattern(pattern)
            resolveBlock(body)
            pop()
        case .fn(let fn):
            declare(fn.name, .function, node: statement.id, decl: .fn(fn))
            model.declared[fn.id] = model.declared[statement.id]
            resolveFunction(fn)
        }
    }

    private mutating func resolveCondition(_ condition: Condition) {
        switch condition {
        case .expr(let expr): resolveExpr(expr)
        case .let(let pattern, let value):
            resolveExpr(value)
            declarePattern(pattern)
        }
    }

    // MARK: Expressions

    mutating func resolveExpr(_ expr: Expr) {
        switch expr.kind {
        case .literal, .self, .error:
            break
        case .name(let name):
            resolve(name, at: expr.id)
        case .unary(_, let operand), .paren(let operand):
            resolveExpr(operand)
        case .binary(_, let left, let right), .index(let left, let right):
            resolveExpr(left)
            resolveExpr(right)
        case .is(let value, let type):
            resolveExpr(value)
            resolveType(type)
        case .call(let callee, let args):
            resolveExpr(callee)
            for arg in args { resolveExpr(arg.value) }
        case .member(let target, _):
            resolveExpr(target)
        case .tuple(let elements):
            for element in elements { resolveExpr(element) }
        case .list(let elements, let rest):
            for element in elements { resolveExpr(element) }
            if let rest { resolveExpr(rest) }
        case .dict(let entries):
            for entry in entries {
                resolveExpr(entry.key)
                resolveExpr(entry.value)
            }
        case .block(let block):
            resolveBlock(block)
        case .if(let condition, let then, let elseBranch):
            push()
            resolveCondition(condition)
            resolveBlock(then)
            pop()
            if let elseBranch { resolveExpr(elseBranch) }
        case .match(let subject, let arms):
            resolveExpr(subject)
            for arm in arms {
                push()
                declarePattern(arm.pattern)
                if let guardExpr = arm.guardExpr { resolveExpr(guardExpr) }
                resolveExpr(arm.body)
                pop()
            }
        case .behavior(let body):
            withBoundary(expr.id) { r in
                r.push()
                r.declareMembers(of: body, owner: nil)
                r.resolveActorBody(body)
                r.pop()
            }
        case .lambda(let params, let returnType, let body):
            withBoundary(expr.id) { r in
                r.push()
                for param in params { r.resolveParam(param) }
                if let returnType { r.resolveType(returnType) }
                switch body {
                case .block(let block): r.resolveBlock(block)
                case .expr(let value): r.resolveExpr(value)
                }
                r.pop()
            }
        case .await(let operand, let failure):
            resolveExpr(operand)
            if let failure {
                push()
                if let binding = failure.binding {
                    declare(binding, .local, node: expr.id, decl: .awaitFailure(expr))
                }
                resolveBlock(failure.block)
                pop()
            }
        }
    }

    // MARK: Patterns

    /// Declares the bindings of `pattern` in the innermost scope and
    /// resolves the names it refers to.
    mutating func declarePattern(_ pattern: Pattern) {
        switch pattern.kind {
        case .wildcard, .literal, .error:
            break
        case .binding(let name):
            declare(name, .local, node: pattern.id, decl: .pattern(pattern))
        case .tagPath(let path):
            if let first = path.first { resolve(first, at: pattern.id) }
        case .tagExpr(let expr):
            resolveExpr(expr)
        case .constructor(let path, let args):
            resolveConstructor(path, at: pattern.id)
            for arg in args ?? [] { declarePattern(arg.pattern) }
        case .tuple(let elements):
            for element in elements { declarePattern(element) }
        case .list(let elements, let rest):
            for element in elements { declarePattern(element) }
            if let rest { declarePattern(rest) }
        case .as(let inner, let name):
            declarePattern(inner)
            declare(name, .local, node: pattern.id, decl: .pattern(pattern))
        case .typed(let inner, let type):
            declarePattern(inner)
            resolveType(type)
        case .or(let alternatives):
            declareAlternatives(alternatives, at: pattern)
        }
    }

    /// The first part of a constructor pattern: a record or enum in scope,
    /// or a module. A bare case name, as in `Circle(_, r)`, is left to the
    /// type checker, which knows the type that is matched.
    private mutating func resolveConstructor(_ path: [Ident], at node: NodeID) {
        guard let first = path.first, let (ids, _) = lookup(first.name) else { return }
        let kind = model[ids[0]].kind
        if kind.isType || kind == .module || kind == .importedValue || kind == .constant {
            model.references[node] = ids
        }
    }

    /// Grammar §6 rule 8: the alternatives of an or-pattern bind the same
    /// names. The bindings of every alternative refer to the symbols of
    /// the first.
    private mutating func declareAlternatives(_ alternatives: [Pattern], at pattern: Pattern) {
        var first: [String: SymbolID]? = nil
        for alternative in alternatives {
            push()
            declarePattern(alternative)
            let bound = scopes.removeLast().compactMapValues(\.first)
            if let first {
                if Set(bound.keys) != Set(first.keys) {
                    let missing = Set(first.keys).symmetricDifference(bound.keys).sorted()
                    diagnostics.error(
                        "the alternatives of an or-pattern bind the same names; '\(missing[0])' is not bound in all of them",
                        in: file, at: alternative.range.range)
                }
                for (node, id) in model.declared where bound.values.contains(id) {
                    if let shared = first[model[id].name] { model.declared[node] = shared }
                }
            } else {
                first = bound
            }
        }
        for (name, id) in (first ?? [:]).sorted(by: { $0.value < $1.value }) {
            enter(Ident(name, model[id].range ?? pattern.range), id)
        }
    }
}
