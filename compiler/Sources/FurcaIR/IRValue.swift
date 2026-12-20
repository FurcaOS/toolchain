import FurcaSyntax

/// The four literals of uFork IR (`docs/ir.md`).
public enum IRLiteral: String, Hashable, Sendable {
    case undef, `nil`, `true`, `false`
}

/// A built-in type of uFork IR, or a custom type with its arity.
public enum IRType: Hashable, Sendable {
    case fixnum, type, pair, dict, instr, actor, sponsor
    /// `{"kind": "type", "arity": n}`, n from 0 to 3.
    case custom(arity: Int)

    public var name: String? {
        switch self {
        case .fixnum: "fixnum"
        case .type: "type"
        case .pair: "pair"
        case .dict: "dict"
        case .instr: "instr"
        case .actor: "actor"
        case .sponsor: "sponsor"
        case .custom: nil
        }
    }
}

/// A reference to a definition of this module or an export of an
/// imported one.
public struct IRRef: Hashable, Sendable {
    public var module: String?
    public var name: String

    public init(module: String? = nil, name: String) {
        self.module = module
        self.name = name
    }
}

/// A selector tag: a position in the tag block of a protocol (object
/// format §4.3). The block's base is chosen when the program is linked,
/// unless `at` fixes it.
public struct TagRef: Hashable, Sendable {
    /// The import key of the module that owns the block, `nil` for this module.
    public var module: String?
    public var block: String
    public var position: Int

    public init(module: String? = nil, block: String, position: Int) {
        self.module = module
        self.block = block
        self.position = position
    }
}

/// The index of an instruction in the arena of its module.
public struct InstrID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let index: Int

    public init(_ index: Int) { self.index = index }

    public static func < (a: InstrID, b: InstrID) -> Bool { a.index < b.index }
    public var description: String { "i\(index)" }
}

/// A value of uFork IR, with the three extensions of the compiler: tag,
/// atom and site references (design: IR with symbolic extensions).
public indirect enum IRValue: Hashable, Sendable {
    case literal(IRLiteral)
    case fixnum(Int64)
    case type(IRType)
    case pair(IRValue, IRValue)
    /// One entry of a dict; `next` is another dict entry or `nil`.
    case dict(key: IRValue, value: IRValue, next: IRValue)
    /// A quad of type `t`, with as many fields as its arity.
    case quad(t: IRValue, fields: [IRValue])
    case ref(IRRef)
    /// The code that starts at an instruction.
    case instr(InstrID)
    case tag(TagRef)
    /// A program-wide atom, such as the symbol `#hello` or the abort kind
    /// `#pattern`: one quad per name for the whole program.
    case atom(String)
    /// The address of the instruction that pushes an abort reason
    /// (object format §8.7).
    case site(InstrID)
    /// The type of symbols: one custom type of arity 1 for the whole
    /// program, whose quads hold the name as a string.
    case symbolType

    public static let undef = IRValue.literal(.undef)
    public static let `nil` = IRValue.literal(.nil)
    public static let `true` = IRValue.literal(.true)
    public static let `false` = IRValue.literal(.false)

    /// The pair-list `a,b,…,tail`.
    public static func list(_ elements: [IRValue], tail: IRValue = .nil) -> IRValue {
        elements.reversed().reduce(tail) { .pair($1, $0) }
    }

    /// A string: the pair-list of its code points, ending in `nil`.
    public static func string(_ scalars: [Unicode.Scalar]) -> IRValue {
        list(scalars.map { .fixnum(Int64($0.value)) })
    }
}
