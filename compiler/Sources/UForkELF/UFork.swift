/// The processor-specific values of object format §3.1 and §3.3.
public enum UFork {
    public static let machine: UInt16 = 0x5546
    public static let flagWord16: UInt32 = 1
    public static let shtImports: UInt32 = 0x7000_0001
    public static let shtInterface: UInt32 = 0x7000_0002
    public static let sttTags: UInt8 = 13
    public static let shnTags: UInt16 = 0xff00
    public static let noteOwner = "Furca"
    public static let ntModule: UInt32 = 1
    public static let ntTarget: UInt32 = 2
    public static let ntDevices: UInt32 = 3
}

/// The word format of a target (object format §2, §3.1).
public enum WordFormat: String, Sendable, Hashable, CaseIterable {
    /// 16-bit big-endian words, for the FPGA.
    case word16
    /// 32-bit little-endian words, for the JavaScript host, the Rust virtual machine and C emulators.
    case word32
    /// 64-bit little-endian words, for the virtual machine of the operating system.
    case word64

    public var is64: Bool { self == .word64 }
    public var order: ByteOrder { self == .word16 ? .big : .little }
    public var flags: UInt32 { self == .word16 ? UFork.flagWord16 : 0 }
    /// *W*, the size of a word in bytes.
    public var wordSize: Int { switch self { case .word16: 2; case .word32: 4; case .word64: 8 } }
    /// *Q*, the size of a quad in bytes.
    public var quadSize: Int { 4 * wordSize }
    public var bits: Int { wordSize * 8 }

    /// The format of a file's header, or nil when uFork does not know it.
    public init?(header: ELFHeader) {
        guard header.machine == UFork.machine else { return nil }
        switch (header.is64, header.order, header.flags) {
        case (false, .big, UFork.flagWord16): self = .word16
        case (false, .little, 0): self = .word32
        case (true, .little, 0): self = .word64
        default: return nil
        }
    }

    public func header(type: UInt16, entry: UInt64 = 0) -> ELFHeader {
        ELFHeader(is64: is64, order: order, type: type, machine: UFork.machine, flags: flags, entry: entry)
    }

    /// The range of fixnums (object format §4.1).
    public var fixnumRange: ClosedRange<Int64> {
        let bits = Int64(self.bits - 2)
        return -(1 << bits)...((1 << bits) - 1)
    }

    /// The largest quad a ROM pointer reaches, plus one.
    public var romLimit: UInt64 {
        switch self { case .word16: 1 << 14; case .word32: 1 << 28; case .word64: 1 << 60 }
    }

    private var fixnumBit: UInt64 { 1 << UInt64(bits - 1) }
    private var mask: UInt64 { bits == 64 ? .max : (1 << UInt64(bits)) - 1 }

    public enum WordError: Error, Equatable {
        case fixnumOutOfRange(Int64)
        case pointerOutOfRange(UInt64)
    }

    /// The word of a value (object format §4.1).
    public func encode(_ word: UForkWord) throws -> UInt64 {
        switch word {
        case .fixnum(let n):
            guard fixnumRange.contains(n) else { throw WordError.fixnumOutOfRange(n) }
            return fixnumBit | (UInt64(bitPattern: n) & (fixnumBit - 1))
        case .rom(let q):
            guard q < romLimit else { throw WordError.pointerOutOfRange(q) }
            return q
        }
    }

    /// The bytes of a quad: T, X, Y, Z, each in the byte order of the format.
    public func bytes(_ quad: [UInt64]) -> [UInt8] {
        var w = ByteWriter(order: order)
        for word in quad { w.unsigned(word & mask, size: wordSize) }
        return w.bytes
    }

    /// The relocation that fills in a value word of this format.
    public var valueRelocation: UForkRelocation {
        switch self { case .word16: .value16; case .word32: .value32; case .word64: .value64 }
    }

    /// The relocation that fills in a tag of this format.
    public var tagRelocation: UForkRelocation {
        switch self { case .word16: .tag16; case .word32: .tag32; case .word64: .tag64 }
    }
}

/// A word that the compiler writes directly.
public enum UForkWord: Hashable, Sendable {
    case fixnum(Int64)
    case rom(UInt64)

    public static let undef = UForkWord.rom(ReservedQuad.undef.rawValue)
}

/// The reserved quads 0 to 15, in the order of uFork `docs/vm.md`.
public enum ReservedQuad: UInt64, Sendable, CaseIterable {
    case undef = 0, nil_, false_, true_, emptyDeque, typeT, fixnumT, sponsorT, actorT, proxyT, stubT, instrT, pairT, dictT, fwdRefT, freeT
}

/// The relocation types of object format §4.2.
public enum UForkRelocation: UInt32, Sendable, CaseIterable {
    case none = 0
    case value32 = 1
    case tag32 = 2
    case value16 = 3
    case tag16 = 4
    case abs32 = 5
    case value64 = 6
    case tag64 = 7
    case abs64 = 8

    /// The size in bytes of the word that it fills in, 0 for `none`.
    public var size: Int {
        switch self {
        case .none: 0
        case .value16, .tag16: 2
        case .value32, .tag32, .abs32: 4
        case .value64, .tag64, .abs64: 8
        }
    }
}

/// The op-codes of the uFork machine (emulator design §7.2, uFork `vm.md`)
/// and the qualifiers of the qualified group (uFork `ufork.js`).
public enum UForkOpcode {
    public static let codes: [String: Int64] = [
        "debug": 0, "jump": 1, "push": 2, "if": 3, "typeq": 5, "eq": 6, "assert": 7,
        "sponsor": 8, "actor": 9, "dict": 10, "deque": 11, "alu": 13, "cmp": 14, "end": 15,
        "quad": 16, "pair": 17, "part": 18, "nth": 19, "pick": 20, "roll": 21, "dup": 22, "drop": 23,
        "msg": 24, "state": 25,
    ]

    public static let qualifiers: [String: [String: Int64]] = [
        "sponsor": ["new": 0, "memory": 1, "events": 2, "cycles": 3, "reclaim": 4, "start": 5, "stop": 6],
        "actor": ["send": 0, "post": 1, "create": 2, "become": 3, "self": 4],
        "dict": ["has": 0, "get": 1, "add": 2, "set": 3, "del": 4],
        "deque": ["new": 0, "empty": 1, "push": 2, "pop": 3, "put": 4, "pull": 5, "len": 6],
        "alu": ["not": 0, "and": 1, "or": 2, "xor": 3, "add": 4, "sub": 5, "mul": 6, "div": 7,
                "lsl": 8, "lsr": 9, "asr": 10, "rol": 11, "ror": 12],
        "cmp": ["eq": 0, "ge": 1, "gt": 2, "lt": 3, "le": 4, "ne": 5],
        "end": ["abort": -1, "stop": 0, "commit": 1],
    ]
}
