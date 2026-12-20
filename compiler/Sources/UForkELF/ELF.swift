/// Constants of the ELF specification that the writer and reader use.
public enum ELF {
    public static let classNone: UInt8 = 0
    public static let class32: UInt8 = 1
    public static let class64: UInt8 = 2
    public static let data2LSB: UInt8 = 1
    public static let data2MSB: UInt8 = 2

    public static let etREL: UInt16 = 1
    public static let etEXEC: UInt16 = 2

    public static let shtNULL: UInt32 = 0
    public static let shtPROGBITS: UInt32 = 1
    public static let shtSYMTAB: UInt32 = 2
    public static let shtSTRTAB: UInt32 = 3
    public static let shtRELA: UInt32 = 4
    public static let shtNOTE: UInt32 = 7
    public static let shtNOBITS: UInt32 = 8
    public static let shtGROUP: UInt32 = 17

    public static let shfWRITE: UInt64 = 0x1
    public static let shfALLOC: UInt64 = 0x2
    public static let shfEXECINSTR: UInt64 = 0x4
    public static let shfINFOLINK: UInt64 = 0x40
    public static let shfGROUP: UInt64 = 0x200

    public static let grpCOMDAT: UInt32 = 1

    public static let shnUNDEF: UInt16 = 0
    public static let shnLORESERVE: UInt16 = 0xff00
    public static let shnABS: UInt16 = 0xfff1
    public static let shnCOMMON: UInt16 = 0xfff2

    public static let stbLOCAL: UInt8 = 0
    public static let stbGLOBAL: UInt8 = 1
    public static let stbWEAK: UInt8 = 2

    public static let sttNOTYPE: UInt8 = 0
    public static let sttOBJECT: UInt8 = 1
    public static let sttFUNC: UInt8 = 2
    public static let sttSECTION: UInt8 = 3

    public static let stvDEFAULT: UInt8 = 0
    public static let stvHIDDEN: UInt8 = 2
}

public enum ELFError: Error, Equatable, CustomStringConvertible {
    case truncated(Int)
    case malformed(String)

    public var description: String {
        switch self {
        case .truncated(let offset): "the file ends before offset \(offset)"
        case .malformed(let what): what
        }
    }
}

/// The identity and fixed fields of an ELF header.
public struct ELFHeader: Sendable, Hashable {
    public var is64: Bool
    public var order: ByteOrder
    public var osabi: UInt8 = 0
    public var type: UInt16
    public var machine: UInt16
    public var flags: UInt32
    public var entry: UInt64 = 0

    public init(is64: Bool, order: ByteOrder, type: UInt16, machine: UInt16, flags: UInt32, entry: UInt64 = 0) {
        self.is64 = is64
        self.order = order
        self.type = type
        self.machine = machine
        self.flags = flags
        self.entry = entry
    }
}

/// A section, by its index in the section header table.
public struct SectionID: Hashable, Sendable {
    public let index: Int

    public init(index: Int) {
        self.index = index
    }
}

/// A symbol, by the order in which it was added; the writer puts the
/// local symbols first and renumbers the others.
public struct SymbolID: Hashable, Sendable {
    public let index: Int

    public init(index: Int) {
        self.index = index
    }
}

public enum SymbolSection: Hashable, Sendable {
    case undefined
    case absolute
    case section(SectionID)
    /// A reserved index, such as `SHN_COMMON` or a processor-specific one.
    case special(UInt16)
}

public struct ELFSymbol: Hashable, Sendable {
    public var name: String
    public var value: UInt64
    public var size: UInt64
    public var type: UInt8
    public var binding: UInt8
    public var visibility: UInt8
    public var section: SymbolSection

    public init(name: String, value: UInt64 = 0, size: UInt64 = 0, type: UInt8, binding: UInt8,
                visibility: UInt8 = ELF.stvDEFAULT, section: SymbolSection) {
        self.name = name
        self.value = value
        self.size = size
        self.type = type
        self.binding = binding
        self.visibility = visibility
        self.section = section
    }
}

public struct ELFRelocation: Hashable, Sendable {
    public var offset: UInt64
    public var symbol: SymbolID
    public var type: UInt32
    public var addend: Int64

    public init(offset: UInt64, symbol: SymbolID, type: UInt32, addend: Int64) {
        self.offset = offset
        self.symbol = symbol
        self.type = type
        self.addend = addend
    }
}

public struct ELFNote: Hashable, Sendable {
    public var owner: String
    public var type: UInt32
    public var descriptor: [UInt8]

    public init(owner: String, type: UInt32, descriptor: [UInt8]) {
        self.owner = owner
        self.type = type
        self.descriptor = descriptor
    }
}

public struct ELFSection: Sendable {
    public enum Content: Sendable {
        case bytes([UInt8])
        case relocations(target: SectionID, [ELFRelocation])
        case group(signature: SymbolID, flags: UInt32, members: [SectionID])
        case notes([ELFNote])
    }

    public var name: String
    public var type: UInt32
    public var flags: UInt64
    public var alignment: UInt64
    public var content: Content
    public var link: UInt32 = 0
    public var info: UInt32 = 0
    public var entrySize: UInt64 = 0

    public init(name: String, type: UInt32, flags: UInt64 = 0, alignment: UInt64 = 1, content: Content) {
        self.name = name
        self.type = type
        self.flags = flags
        self.alignment = alignment
        self.content = content
    }
}

/// An ELF file under construction: sections in the order added, after the
/// null section, then `.symtab`, `.strtab` and `.shstrtab`. The output
/// depends only on what was added and in which order.
public struct ELFWriter: Sendable {
    public var header: ELFHeader
    public private(set) var sections: [ELFSection] = []
    public private(set) var symbols: [ELFSymbol] = []
    private var sectionSymbols: [Int: SymbolID] = [:]

    public init(header: ELFHeader) {
        self.header = header
    }

    @discardableResult
    public mutating func add(_ section: ELFSection) -> SectionID {
        sections.append(section)
        return SectionID(index: sections.count)
    }

    public mutating func replace(_ id: SectionID, with section: ELFSection) {
        sections[id.index - 1] = section
    }

    @discardableResult
    public mutating func add(_ symbol: ELFSymbol) -> SymbolID {
        symbols.append(symbol)
        return SymbolID(index: symbols.count - 1)
    }

    /// The section symbol of `section`, added on first use.
    public mutating func sectionSymbol(_ section: SectionID) -> SymbolID {
        if let id = sectionSymbols[section.index] { return id }
        let id = add(ELFSymbol(name: "", type: ELF.sttSECTION, binding: ELF.stbLOCAL, section: .section(section)))
        sectionSymbols[section.index] = id
        return id
    }

    public mutating func setSize(of symbol: SymbolID, _ size: UInt64) {
        symbols[symbol.index].size = size
    }

    public var symtabIndex: Int { sections.count + 1 }

    // MARK: Writing

    private var wordSize: Int { header.is64 ? 8 : 4 }

    /// The final position of each symbol: index 0 is the null symbol, then
    /// the local symbols, then the others, each in the order added.
    private func symbolOrder() -> (order: [Int], index: [Int]) {
        let locals = symbols.indices.filter { symbols[$0].binding == ELF.stbLOCAL }
        let others = symbols.indices.filter { symbols[$0].binding != ELF.stbLOCAL }
        let order = locals + others
        var index = [Int](repeating: 0, count: symbols.count)
        for (position, original) in order.enumerated() { index[original] = position + 1 }
        return (order, index)
    }

    public func write() -> [UInt8] {
        let (order, symbolIndex) = symbolOrder()
        let symtab = symtabIndex
        let strtab = symtab + 1
        let shstrtab = symtab + 2

        var strings = StringTable()
        var sectionNames = StringTable()

        // Contents.
        var contents: [[UInt8]] = []
        var headers: [(name: UInt32, type: UInt32, flags: UInt64, link: UInt32, info: UInt32, align: UInt64, entsize: UInt64)] = []
        for section in sections {
            var link = section.link, info = section.info, entsize = section.entrySize
            var w = ByteWriter(order: header.order)
            switch section.content {
            case .bytes(let b):
                w.bytes(b)
            case .relocations(let target, let entries):
                for r in entries {
                    let sym = UInt64(symbolIndex[r.symbol.index])
                    if header.is64 {
                        w.u64(r.offset)
                        w.u64(sym << 32 | UInt64(r.type))
                        w.u64(UInt64(bitPattern: r.addend))
                    } else {
                        w.u32(UInt32(truncatingIfNeeded: r.offset))
                        w.u32(UInt32(truncatingIfNeeded: sym << 8 | UInt64(r.type & 0xff)))
                        w.u32(UInt32(truncatingIfNeeded: r.addend))
                    }
                }
                link = UInt32(symtab)
                info = UInt32(target.index)
                entsize = header.is64 ? 24 : 12
            case .group(let signature, let flags, let members):
                w.u32(flags)
                for m in members { w.u32(UInt32(m.index)) }
                link = UInt32(symtab)
                info = UInt32(symbolIndex[signature.index])
                entsize = 4
            case .notes(let notes):
                for note in notes {
                    let name = Array(note.owner.utf8) + [0]
                    w.u32(UInt32(name.count))
                    w.u32(UInt32(note.descriptor.count))
                    w.u32(note.type)
                    w.bytes(name)
                    w.align(4)
                    w.bytes(note.descriptor)
                    w.align(4)
                }
            }
            contents.append(w.bytes)
            headers.append((sectionNames.add(section.name), section.type, section.flags, link, info, section.alignment, entsize))
        }

        // Symbol table.
        var symbolBytes = ByteWriter(order: header.order)
        symbolBytes.bytes([UInt8](repeating: 0, count: header.is64 ? 24 : 16))
        for original in order {
            let s = symbols[original]
            let name = s.name.isEmpty ? 0 : strings.add(s.name)
            let infoByte = s.binding << 4 | (s.type & 0xf)
            let shndx: UInt16 = switch s.section {
            case .undefined: ELF.shnUNDEF
            case .absolute: ELF.shnABS
            case .section(let id): UInt16(id.index)
            case .special(let index): index
            }
            if header.is64 {
                symbolBytes.u32(name)
                symbolBytes.u8(infoByte)
                symbolBytes.u8(s.visibility)
                symbolBytes.u16(shndx)
                symbolBytes.u64(s.value)
                symbolBytes.u64(s.size)
            } else {
                symbolBytes.u32(name)
                symbolBytes.u32(UInt32(truncatingIfNeeded: s.value))
                symbolBytes.u32(UInt32(truncatingIfNeeded: s.size))
                symbolBytes.u8(infoByte)
                symbolBytes.u8(s.visibility)
                symbolBytes.u16(shndx)
            }
        }
        let firstGlobal = 1 + order.prefix { symbols[$0].binding == ELF.stbLOCAL }.count
        contents.append(symbolBytes.bytes)
        headers.append((sectionNames.add(".symtab"), ELF.shtSYMTAB, 0, UInt32(strtab), UInt32(firstGlobal), UInt64(wordSize), header.is64 ? 24 : 16))
        let strtabName = sectionNames.add(".strtab")
        let shstrtabName = sectionNames.add(".shstrtab")
        contents.append(strings.bytes)
        headers.append((strtabName, ELF.shtSTRTAB, 0, 0, 0, 1, 0))
        contents.append(sectionNames.bytes)
        headers.append((shstrtabName, ELF.shtSTRTAB, 0, 0, 0, 1, 0))

        // Layout: header, contents, section header table.
        let ehsize = header.is64 ? 64 : 52
        let shentsize = header.is64 ? 64 : 40
        var body = ByteWriter(order: header.order)
        body.bytes([UInt8](repeating: 0, count: ehsize))
        var offsets: [Int] = []
        for (i, content) in contents.enumerated() {
            body.align(max(1, Int(headers[i].align)))
            offsets.append(body.bytes.count)
            body.bytes(content)
        }
        body.align(wordSize)
        let shoff = body.bytes.count
        // Null section header.
        body.bytes([UInt8](repeating: 0, count: shentsize))
        for (i, h) in headers.enumerated() {
            let size = UInt64(contents[i].count)
            if header.is64 {
                body.u32(h.name); body.u32(h.type); body.u64(h.flags); body.u64(0)
                body.u64(UInt64(offsets[i])); body.u64(size); body.u32(h.link); body.u32(h.info)
                body.u64(h.align); body.u64(h.entsize)
            } else {
                body.u32(h.name); body.u32(h.type); body.u32(UInt32(h.flags)); body.u32(0)
                body.u32(UInt32(offsets[i])); body.u32(UInt32(size)); body.u32(h.link); body.u32(h.info)
                body.u32(UInt32(h.align)); body.u32(UInt32(h.entsize))
            }
        }

        var head = ByteWriter(order: header.order)
        head.bytes([0x7f, 0x45, 0x4c, 0x46, header.is64 ? ELF.class64 : ELF.class32,
                    header.order == .little ? ELF.data2LSB : ELF.data2MSB, 1, header.osabi])
        head.bytes([UInt8](repeating: 0, count: 8))
        head.u16(header.type)
        head.u16(header.machine)
        head.u32(1)
        if header.is64 {
            head.u64(header.entry); head.u64(0); head.u64(UInt64(shoff))
        } else {
            head.u32(UInt32(header.entry)); head.u32(0); head.u32(UInt32(shoff))
        }
        head.u32(header.flags)
        head.u16(UInt16(ehsize))
        head.u16(0)
        head.u16(0)
        head.u16(UInt16(shentsize))
        head.u16(UInt16(headers.count + 1))
        head.u16(UInt16(shstrtab))
        var bytes = body.bytes
        bytes.replaceSubrange(0..<ehsize, with: head.bytes)
        return bytes
    }
}

/// A string table: the empty string at 0, then each string once, in the
/// order of first use.
struct StringTable {
    private(set) var bytes: [UInt8] = [0]
    private var offsets: [String: UInt32] = ["": 0]

    mutating func add(_ s: String) -> UInt32 {
        if let offset = offsets[s] { return offset }
        let offset = UInt32(bytes.count)
        bytes += Array(s.utf8) + [0]
        offsets[s] = offset
        return offset
    }
}
