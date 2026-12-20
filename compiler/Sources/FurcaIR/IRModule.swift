import FurcaSyntax

/// A definition of an IR module.
public struct IRDefinition: Hashable, Sendable {
    public var name: String
    public var value: IRValue
    public var debug: SourceRange?

    public init(name: String, value: IRValue, debug: SourceRange? = nil) {
        self.name = name
        self.value = value
        self.debug = debug
    }
}

/// The tag block of a protocol: its members in order, and the base that
/// `at` fixes, if any (object format §4.3).
public struct TagBlock: Hashable, Sendable {
    public var name: String
    public var members: [String]
    public var fixedBase: Int?

    public init(name: String, members: [String], fixedBase: Int? = nil) {
        self.name = name
        self.members = members
        self.fixedBase = fixedBase
    }
}

/// One uFork IR module, with the instructions of all its code in one
/// arena so that code can form graphs.
public struct IRModule: Hashable, Sendable {
    public var imports: [(name: String, src: String)] = []
    public var definitions: [IRDefinition] = []
    public var exports: [String] = []
    public var instructions: [Instruction] = []
    public var tagBlocks: [TagBlock] = []
    /// The source file, for debug objects.
    public var source: String

    public init(source: String) {
        self.source = source
    }

    public subscript(id: InstrID) -> Instruction {
        get { instructions[id.index] }
        set { instructions[id.index] = newValue }
    }

    public func definition(named name: String) -> IRDefinition? {
        definitions.first { $0.name == name }
    }

    public static func == (a: IRModule, b: IRModule) -> Bool {
        a.imports.map(\.name) == b.imports.map(\.name) && a.imports.map(\.src) == b.imports.map(\.src)
            && a.definitions == b.definitions && a.exports == b.exports && a.instructions == b.instructions
            && a.tagBlocks == b.tagBlocks && a.source == b.source
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(definitions)
        hasher.combine(instructions)
    }
}
