import FurcaSema
import FurcaSyntax

/// Where a name's value is while code runs.
enum Local: Hashable {
    /// At a fixed position of the stack of the current code, counted from
    /// its bottom.
    case stack(Int)
    /// A field of the current actor's state, from 1.
    case state(Int)
}

/// The code being lowered: a function, a handler or an entry point.
struct Frame {
    enum Kind {
        /// The arguments are at the bottom, then the return address.
        case function(arguments: Int)
        /// A handler of a behavior; `reply` holds the stack position of
        /// the customer when the handler declares a reply type.
        case handler(reply: Int?)
        case entry
    }

    var kind: Kind
    /// For each loop, from outermost: the head to continue at, the depth
    /// at its head, and the flows that `break` leaves.
    var loops: [Loop] = []
}

/// A loop being lowered: the depth of the stack at its head, and the
/// flows that `break` and `continue` leave there.
struct Loop {
    var depth: Int
    var breaks: [Flow] = []
    var continues: [Flow] = []
}

/// Lowers a checked module to uFork IR as grammar §7 maps it.
public struct Lowering {
    let model: SemanticModel
    let file: SourceFile
    var builder: IRBuilder
    /// The definition names of declarations, functions, types and values.
    var names: [SymbolID: String] = [:]
    /// The import key of each imported module, by its source.
    var importKeys: [String: String] = [:]
    /// The import key of each import declaration, by its node.
    var importDeclKeys: [NodeID: String] = [:]
    /// The import key of each imported item, by its node.
    var importItemKeys: [NodeID: String] = [:]
    var scopes: [[SymbolID: Local]] = []
    var frame = Frame(kind: .entry)
    /// The entries of functions, by symbol, for direct calls.
    var entries: [SymbolID: InstrID] = [:]
    var pendingFunctions: [(SymbolID, FnDecl)] = []
    /// The receiver of the method being lowered.
    var receiver: Local?
    /// The state that the current handler copied to the stack because it
    /// assigns fields.
    var assignedState: [SymbolID]?
    /// Where a handler or entry point that awaits keeps `self`: after an
    /// `await`, its code runs in the continuation actor, where `self`
    /// still denotes the original actor (rule 4).
    var selfSlot: Local?

    public init(model: SemanticModel, file: SourceFile) {
        self.model = model
        self.file = file
        self.builder = IRBuilder(module: IRModule(source: file.name))
    }

    /// Lowers `module` and returns its IR.
    public static func lower(_ module: Module, model: SemanticModel, file: SourceFile) -> IRModule {
        var lowering = Lowering(model: model, file: file)
        lowering.lowerModule(module)
        return lowering.builder.module
    }

    // MARK: Module

    mutating func lowerModule(_ module: Module) {
        lowerImports(module.imports)
        assignNames(module)
        declareTagBlocks(module)
        for item in module.items {
            lowerDeclaration(item.decl)
        }
        lowerPendingFunctions()
        for item in module.items where item.isExported {
            guard let id = model.declared[item.decl.id], let name = names[id] else { continue }
            builder.module.exports.append(name)
        }
        for item in module.items {
            switch item.decl.kind {
            case .boot: builder.module.exports.append("boot")
            case .test: if !builder.module.exports.contains("test") { builder.module.exports.append("test") }
            default: break
            }
        }
    }

    mutating func lowerImports(_ imports: [ImportDecl]) {
        for decl in imports {
            let src: String
            var key: String
            switch decl.kind {
            case .module(let local, .string(let s, _)):
                src = s
                key = local.name
            case .items(_, .string(let s, _)):
                src = s
                key = Self.importKey(for: s)
            case .module(let local, .package(let path)):
                src = path.segments.map(\.name).joined(separator: ".")
                key = local.name
            case .items(_, .package(let path)), .package(let path):
                src = path.segments.map(\.name).joined(separator: ".")
                key = path.segments.last?.name ?? src
            }
            if let known = importKeys[src] {
                recordImport(decl, key: known)
                continue
            }
            let taken = Set(builder.module.imports.map(\.name))
            var unique = key
            var n = 1
            while taken.contains(unique) {
                unique = "\(key)\(n)"
                n += 1
            }
            key = unique
            importKeys[src] = key
            builder.module.imports.append((key, src))
            recordImport(decl, key: key)
        }
    }

    private mutating func recordImport(_ decl: ImportDecl, key: String) {
        importDeclKeys[decl.id] = key
        if case .items(let items, _) = decl.kind {
            for item in items { importItemKeys[item.id] = key }
        }
    }

    /// `https://ufork.org/lib/dev.asm` gives `dev`.
    static func importKey(for src: String) -> String {
        let last = src.split(separator: "/").last.map(String.init) ?? src
        return last.split(separator: ".").first.map(String.init) ?? last
    }

    /// The import key of the module that `id`, an imported value or
    /// module, comes from.
    func importKey(of id: SymbolID) -> String? {
        switch model[id].decl {
        case .importDecl(let d): return importDeclKeys[d.id]
        case .importItem(let item): return importItemKeys[item.id]
        default: return nil
        }
    }

    mutating func assignNames(_ module: Module) {
        var used: [String: Int] = [:]
        func unique(_ name: String) -> String {
            let count = used[name, default: 0]
            used[name] = count + 1
            return count == 0 ? name : "\(name)#\(count)"
        }
        for item in module.items {
            guard let id = model.declared[item.decl.id] else { continue }
            names[id] = unique(model[id].name)
            for member in model.memberOrder[id] ?? [] {
                switch model[member].kind {
                case .function, .enumCase:
                    names[member] = unique("\(model[id].name).\(model[member].name)")
                default:
                    break
                }
            }
        }
    }

    /// The reference to a top-level symbol of this module or an imported
    /// one.
    func ref(_ id: SymbolID) -> IRValue {
        if model[id].kind == .importedValue, let key = importKey(of: id) {
            var name = model[id].name
            if case .importItem(let item) = model[id].decl { name = item.name.name }
            return .ref(IRRef(module: key, name: name))
        }
        if let key = originKey(id) {
            var name = model[id].name
            if model[id].kind == .enumCase || model[id].kind == .function, let parent = model[id].parent,
               model[parent].kind != .module {
                name = "\(model[parent].name).\(name)"
            }
            return .ref(IRRef(module: key, name: name))
        }
        return .ref(IRRef(name: names[id] ?? model[id].name))
    }

    // MARK: Declarations

    mutating func lowerDeclaration(_ decl: Decl) {
        let id = model.declared[decl.id]
        switch decl.kind {
        case .const(let declaration):
            guard let id else { return }
            let value = model.constantValues[id].map { constant(of: $0) } ?? .undef
            builder.define(names[id]!, value, debug: declaration.value.range)
        case .record(let record):
            guard let id else { return }
            builder.define(names[id]!, .type(.custom(arity: min(record.fields?.count ?? 0, 3))), debug: decl.range)
            for method in record.methods { queueFunction(method) }
        case .enum(let enumDecl):
            guard let id else { return }
            for enumCase in enumDecl.cases {
                guard let caseID = model.declared[enumCase.id] else { continue }
                let fields = enumCase.fields?.count ?? 0
                builder.define(typeName(caseID), .type(.custom(arity: min(fields, 3))), debug: enumCase.range)
                if enumCase.fields == nil {
                    builder.define(names[caseID]!, .quad(t: .ref(IRRef(name: typeName(caseID))), fields: []),
                                   debug: enumCase.range)
                }
            }
            _ = id
            for method in enumDecl.methods { queueFunction(method) }
        case .fn(let fn):
            queueFunction(fn)
        case .actor(let actor):
            guard let id else { return }
            lowerBehavior(actor, id: id, range: decl.range)
        case .boot(let boot):
            lowerEntryPoint(name: "boot", parameter: boot.parameter, body: boot.body, range: decl.range)
        case .test(let test):
            let name = builder.module.definitions.contains { $0.name == "test" } ? nil : "test"
            lowerEntryPoint(name: name ?? "test#\(builder.module.definitions.count)", parameter: test.parameter,
                            body: test.body, range: decl.range)
        case .typeAlias, .protocol, .projection, .mixin:
            break
        }
    }

    /// The name of the custom type of a record or enum case.
    func typeName(_ id: SymbolID) -> String {
        var name = names[id] ?? model[id].name
        if names[id] == nil, model[id].kind == .enumCase, let parent = model[id].parent {
            name = "\(model[parent].name).\(name)"
        }
        return model[id].kind == .enumCase ? "\(name).type" : name
    }

    /// The custom type of a record or enum case, of this module or an
    /// imported one.
    func typeRef(_ id: SymbolID) -> IRValue {
        .ref(IRRef(module: originKey(id), name: typeName(id)))
    }

    /// The import key of the Furca module that declares `id`, or `nil`
    /// for a symbol of this module.
    func originKey(_ id: SymbolID) -> String? {
        guard let origin = model[id].origin else { return nil }
        return importKeys[origin] ?? builder.module.imports.first { $0.src.hasSuffix(origin) }?.name ?? origin
    }

    mutating func queueFunction(_ fn: FnDecl) {
        guard let id = model.declared[fn.id] else { return }
        if names[id] == nil {
            // A local function, or a method of a mixin.
            let owner = model[id].parent.map { "\(model[$0].name)." } ?? ""
            names[id] = "\(owner)\(model[id].name)#\(pendingFunctions.count)"
        }
        pendingFunctions.append((id, fn))
    }

    mutating func lowerPendingFunctions() {
        var index = 0
        while index < pendingFunctions.count {
            let (id, fn) = pendingFunctions[index]
            index += 1
            if entries[id] == nil { lowerFunction(fn, id: id) }
        }
    }

    // MARK: Locals

    mutating func pushScope() { scopes.append([:]) }
    mutating func popScope() { scopes.removeLast() }

    mutating func bind(_ id: SymbolID, _ local: Local) {
        if scopes.isEmpty { scopes.append([:]) }
        scopes[scopes.count - 1][id] = local
    }

    func local(_ id: SymbolID) -> Local? {
        for scope in scopes.reversed() {
            if let found = scope[id] { return found }
        }
        return nil
    }

    /// Pushes the value of a local.
    mutating func load(_ local: Local, debug range: SourceRange?) {
        switch local {
        case .stack(let slot):
            builder.emit(.pick(builder.depth - slot), debug: range)
        case .state(let index):
            builder.emit(.state(index), debug: range)
        }
    }

    /// Replaces the local at `slot` by the value on top of the stack.
    mutating func store(slot: Int, debug range: SourceRange?) {
        let depth = builder.depth  // with the new value on top
        builder.emit(.roll(depth - slot), debug: range)  // the old value to the top
        builder.emit(.drop(1), debug: range)
        let position = builder.depth - slot
        if position > 1 { builder.emit(.roll(-position), debug: range) }
    }

    /// Drops `count` items under the top of the stack.
    mutating func dropUnder(_ count: Int, debug range: SourceRange?) {
        guard count > 0 else { return }
        builder.emit(.roll(-(count + 1)), debug: range)
        builder.emit(.drop(count), debug: range)
    }

    /// Reverses the order of the top `count` items.
    mutating func reverse(_ count: Int, debug range: SourceRange?) {
        guard count > 1 else { return }
        for k in 2...count { builder.emit(.roll(k), debug: range) }
    }
}
