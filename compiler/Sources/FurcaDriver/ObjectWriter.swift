import Crypto
import FurcaIR
import UForkELF

/// The build profile (object format §9).
public enum BuildProfile: String, Sendable, CaseIterable {
    case debug
    case release

    var code: UInt8 { self == .debug ? 0 : 1 }
}

/// An imported module as `.furca.imports` records it (object format §5.6).
public struct ObjectImport: Sendable, Hashable {
    public var name: String
    public var isSrc: Bool
    /// The hash of the interface that this module was checked against;
    /// all zeros for a module in another language.
    public var interfaceHash: [UInt8]

    public init(name: String, isSrc: Bool, interfaceHash: [UInt8] = [UInt8](repeating: 0, count: 32)) {
        self.name = name
        self.isSrc = isSrc
        self.interfaceHash = interfaceHash
    }
}

/// The interface of a module (object format §5.7).
public struct ObjectInterface: Sendable, Hashable {
    public struct Origin: Sendable, Hashable {
        public var start: Int
        public var length: Int
        public var sourceStart: Int

        public init(start: Int, length: Int, sourceStart: Int) {
            self.start = start
            self.length = length
            self.sourceStart = sourceStart
        }
    }

    public var text: String
    public var hidden: [String]
    public var origins: [Origin]

    public init(text: String = "", hidden: [String] = [], origins: [Origin] = []) {
        self.text = text
        self.hidden = hidden
        self.origins = origins
    }

    /// The bytes after the hash.
    func body(order: ByteOrder) -> [UInt8] {
        var w = FieldWriter(order: order)
        w.str(text)
        w.uleb(UInt64(hidden.count))
        hidden.forEach { w.str($0) }
        w.uleb(UInt64(origins.count))
        for o in origins {
            w.uleb(UInt64(o.start))
            w.uleb(UInt64(o.length))
            w.uleb(UInt64(o.sourceStart))
        }
        return w.bytes
    }

    /// The SHA-256 digest of the section after its hash field.
    public func hash(order: ByteOrder = .little) -> [UInt8] {
        Array(SHA256.hash(data: body(order: order)))
    }
}

/// Everything that an object holds besides the IR.
public struct ObjectOptions: Sendable {
    /// The name of the module, as in symbol names (object format §5.2).
    public var moduleName: String
    public var format: WordFormat
    public var profile: BuildProfile
    public var language = "furca"
    public var producer = "furca 0.1.0"
    /// The source text, whose digest goes into the module note.
    public var source: String
    /// The imported modules, by the import key that the IR uses.
    public var imports: [String: ObjectImport] = [:]
    /// The imported names that an import item gives a type, as symbol and type.
    public var typedImports: [(symbol: String, type: String)] = []
    public var interface = ObjectInterface()

    public init(moduleName: String, format: WordFormat, profile: BuildProfile, source: String) {
        self.moduleName = moduleName
        self.format = format
        self.profile = profile
        self.source = source
    }
}

/// Writes one module as an ELF relocatable object (object format §5).
public struct ObjectWriter {
    /// Where a quad is: its declaration, its section kind, its index.
    struct Location: Hashable {
        var declaration: Int
        var text: Bool
        var index: Int
    }

    /// A word of a quad before the sections exist.
    enum Word: Hashable {
        case direct(UForkWord)
        case local(Location)
        case symbol(String, addend: Int64, tag: Bool)
    }

    struct Declaration {
        var name: String
        var text: [[Word]] = []
        var rodata: [[Word]] = []
    }

    public enum WriteError: Error, Equatable, CustomStringConvertible {
        case word(String)
        case unknownDefinition(String)

        public var description: String {
            switch self {
            case .word(let what): "a value does not fit the word format: \(what)"
            case .unknownDefinition(let name): "the IR refers to '\(name)', which it does not define"
            }
        }
    }

    let module: IRModule
    let options: ObjectOptions
    var declarations: [Declaration] = []
    var declarationIndex: [String: Int] = [:]
    var instructionLocation: [Int: Location] = [:]
    var definitionWord: [String: Word] = [:]
    var definitionsByName: [String: IRDefinition] = [:]
    var atoms: [String] = []
    var usesSymbolType = false
    var current = 0

    public init(module: IRModule, options: ObjectOptions) {
        self.module = module
        self.options = options
        for definition in module.definitions where definitionsByName[definition.name] == nil {
            definitionsByName[definition.name] = definition
        }
    }

    /// The declaration that a definition belongs to: `T.m` and `E.C.type`
    /// belong to `T` and `E`.
    static func declarationName(of definition: String) -> String {
        String(definition.split(separator: ".", maxSplits: 1).first ?? Substring(definition))
    }

    var self_: String { options.moduleName }

    func moduleName(forKey key: String) -> String {
        if let imported = options.imports[key] { return imported.name }
        return module.imports.first { $0.name == key }?.src ?? key
    }

    // MARK: Building quads

    mutating func declaration(_ name: String) -> Int {
        if let index = declarationIndex[name] { return index }
        declarations.append(Declaration(name: name))
        declarationIndex[name] = declarations.count - 1
        return declarations.count - 1
    }

    /// Assigns every instruction reachable from the definitions to the
    /// declaration of the first definition that reaches it, in the order
    /// in which they run: each instruction is followed by its `k`.
    mutating func assignInstructions() {
        for definition in module.definitions {
            let d = declaration(Self.declarationName(of: definition.name))
            var roots: [InstrID] = []
            collectInstructions(in: definition.value, into: &roots)
            var pending = roots
            while !pending.isEmpty {
                var next: InstrID? = pending.removeFirst()
                while let id = next, instructionLocation[id.index] == nil {
                    instructionLocation[id.index] = Location(declaration: d, text: true, index: declarations[d].text.count)
                    declarations[d].text.append([])
                    let instr = module.instructions[id.index]
                    var later: [InstrID] = []
                    switch instr.op {
                    case .push(let v), .typeq(let v), .eq(let v), .assert(let v): collectInstructions(in: v, into: &later)
                    default: break
                    }
                    if case .instr(let f)? = instr.f { later.insert(f, at: 0) }
                    if case .value(let v)? = instr.k { collectInstructions(in: v, into: &later) }
                    if case .value(let v)? = instr.f { collectInstructions(in: v, into: &later) }
                    pending = later + pending
                    if case .instr(let k)? = instr.k { next = k } else { next = nil }
                }
            }
        }
    }

    func collectInstructions(in value: IRValue, into result: inout [InstrID]) {
        switch value {
        case .instr(let id), .site(let id): result.append(id)
        case .pair(let a, let b):
            collectInstructions(in: a, into: &result)
            collectInstructions(in: b, into: &result)
        case .dict(let k, let v, let n):
            collectInstructions(in: k, into: &result)
            collectInstructions(in: v, into: &result)
            collectInstructions(in: n, into: &result)
        case .quad(let t, let fields):
            collectInstructions(in: t, into: &result)
            fields.forEach { collectInstructions(in: $0, into: &result) }
        default: break
        }
    }

    mutating func allocate(_ quad: [Word]) -> Location {
        declarations[current].rodata.append(quad)
        return Location(declaration: current, text: false, index: declarations[current].rodata.count - 1)
    }

    mutating func reserve() -> Location {
        allocate([])
    }

    mutating func fill(_ location: Location, _ quad: [Word]) {
        if location.text {
            declarations[location.declaration].text[location.index] = quad
        } else {
            declarations[location.declaration].rodata[location.index] = quad
        }
    }

    static let undef = Word.direct(.undef)

    static func reserved(_ q: ReservedQuad) -> Word { .direct(.rom(q.rawValue)) }

    mutating func word(_ value: IRValue) throws -> Word {
        switch value {
        case .literal(let literal):
            switch literal {
            case .undef: return Self.reserved(.undef)
            case .nil: return Self.reserved(.nil_)
            case .false: return Self.reserved(.false_)
            case .true: return Self.reserved(.true_)
            }
        case .fixnum(let n):
            return .direct(.fixnum(n))
        case .type(let type):
            switch type {
            case .type: return Self.reserved(.typeT)
            case .fixnum: return Self.reserved(.fixnumT)
            case .sponsor: return Self.reserved(.sponsorT)
            case .actor: return Self.reserved(.actorT)
            case .instr: return Self.reserved(.instrT)
            case .pair: return Self.reserved(.pairT)
            case .dict: return Self.reserved(.dictT)
            case .custom(let arity):
                return .local(allocate([Self.reserved(.typeT), .direct(.fixnum(Int64(arity))), Self.undef, Self.undef]))
            }
        case .pair, .dict, .quad:
            let location = reserve()
            try fill(location, quad(of: value))
            return .local(location)
        case .ref(let ref):
            if let key = ref.module {
                return .symbol("\(moduleName(forKey: key))::\(ref.name)", addend: 0, tag: false)
            }
            return try definition(ref.name)
        case .instr(let id), .site(let id):
            guard let location = instructionLocation[id.index] else { throw WriteError.unknownDefinition("\(id)") }
            return .local(location)
        case .tag(let tag):
            let owner = tag.module.map(moduleName(forKey:)) ?? self_
            return .symbol("\(owner)::\(tag.block)", addend: Int64(tag.position), tag: true)
        case .atom(let name):
            if !atoms.contains(name) { atoms.append(name) }
            usesSymbolType = true
            return .symbol("#\(name)", addend: 0, tag: false)
        case .symbolType:
            usesSymbolType = true
            return .symbol("#:symbol_t", addend: 0, tag: false)
        }
    }

    mutating func quad(of value: IRValue) throws -> [Word] {
        switch value {
        case .pair(let head, let tail):
            return [Self.reserved(.pairT), try word(head), try word(tail), Self.undef]
        case .dict(let key, let v, let next):
            return [Self.reserved(.dictT), try word(key), try word(v), try word(next)]
        case .quad(let t, let fields):
            var quad = [try word(t)]
            for field in fields.prefix(3) { quad.append(try word(field)) }
            while quad.count < 4 { quad.append(Self.undef) }
            return quad
        default:
            preconditionFailure("not a quad: \(value)")
        }
    }

    /// The word of a definition of this module, made on first use.
    mutating func definition(_ name: String) throws -> Word {
        if let word = definitionWord[name] { return word }
        guard let definition = definitionsByName[name] else { throw WriteError.unknownDefinition(name) }
        let saved = current
        current = declaration(Self.declarationName(of: name))
        defer { current = saved }
        switch definition.value {
        case .pair, .dict, .quad:
            let location = reserve()
            definitionWord[name] = .local(location)
            try fill(location, quad(of: definition.value))
        default:
            definitionWord[name] = .local(Location(declaration: -1, text: false, index: -1))
            definitionWord[name] = try word(definition.value)
        }
        return definitionWord[name]!
    }

    func link(_ link: IRLink?, _ write: (IRValue) throws -> Word) rethrows -> Word {
        switch link {
        case .instr(let id)?: return .local(instructionLocation[id.index]!)
        case .value(let v)?: return try write(v)
        case nil: return Self.undef
        }
    }

    mutating func encodeInstructions() throws {
        for (index, location) in instructionLocation.sorted(by: { ($0.value.declaration, $0.value.index) < ($1.value.declaration, $1.value.index) }) {
            current = location.declaration
            let instr = module.instructions[index]
            let opcode = Word.direct(.fixnum(UForkOpcode.codes[instr.op.name]!))
            func qualifier(_ name: String) -> Word { .direct(.fixnum(UForkOpcode.qualifiers[instr.op.name]![name]!)) }
            var quad: [Word] = [Self.reserved(.instrT), opcode]
            switch instr.op {
            case .push(let v), .typeq(let v), .eq(let v), .assert(let v):
                quad += [try word(v), try link(instr.k) { try word($0) }]
            case .if:
                quad += [try link(instr.k) { try word($0) }, try link(instr.f) { try word($0) }]
            case .jump:
                quad += [Self.undef, Self.undef]
            case .end(let op):
                quad += [qualifier(op.rawValue), Self.undef]
            case .dict(let op):
                quad += [qualifier(op.rawValue), try link(instr.k) { try word($0) }]
            case .alu(let op):
                quad += [qualifier(op.rawValue), try link(instr.k) { try word($0) }]
            case .cmp(let op):
                quad += [qualifier(op.rawValue), try link(instr.k) { try word($0) }]
            case .actor(let op):
                quad += [qualifier(op.rawValue), try link(instr.k) { try word($0) }]
            case .quad(let n), .pair(let n), .part(let n), .nth(let n), .drop(let n), .pick(let n),
                 .dup(let n), .roll(let n), .msg(let n), .state(let n):
                quad += [.direct(.fixnum(Int64(n))), try link(instr.k) { try word($0) }]
            }
            fill(location, quad)
        }
    }

    mutating func encodeDefinitions() throws {
        for definition in module.definitions {
            _ = try self.definition(definition.name)
        }
    }

    /// The atoms and `symbol_t` as declarations of their own, after the others.
    mutating func encodeAtoms() {
        for atom in atoms.sorted() {
            current = declaration("#\(atom)")
            let head = reserve()
            var next: Word = Self.reserved(.nil_)
            var pairs: [Location] = []
            for _ in atom.unicodeScalars { pairs.append(reserve()) }
            for (scalar, location) in zip(atom.unicodeScalars, pairs).reversed() {
                fill(location, [Self.reserved(.pairT), .direct(.fixnum(Int64(scalar.value))), next, Self.undef])
                next = .local(location)
            }
            fill(head, [.symbol("#:symbol_t", addend: 0, tag: false), next, Self.undef, Self.undef])
        }
        if usesSymbolType {
            current = declaration("#:symbol_t")
            _ = allocate([Self.reserved(.typeT), .direct(.fixnum(1)), Self.undef, Self.undef])
        }
    }

    // MARK: Writing

    /// The bytes of the object.
    public static func write(_ module: IRModule, options: ObjectOptions) throws -> [UInt8] {
        var writer = ObjectWriter(module: module, options: options)
        writer.assignInstructions()
        try writer.encodeInstructions()
        try writer.encodeDefinitions()
        writer.encodeAtoms()
        return try writer.emit()
    }
}
