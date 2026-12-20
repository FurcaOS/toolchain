/// A parsed ELF file: enough to check what the writer wrote and for the
/// driver to read the Furca sections of imported objects.
public struct ELFFile: Sendable {
    public struct Section: Sendable {
        public var name: String
        public var type: UInt32
        public var flags: UInt64
        public var offset: UInt64
        public var size: UInt64
        public var link: UInt32
        public var info: UInt32
        public var alignment: UInt64
        public var entrySize: UInt64
        public var data: [UInt8]
    }

    public struct Symbol: Sendable, Hashable {
        public var name: String
        public var value: UInt64
        public var size: UInt64
        public var type: UInt8
        public var binding: UInt8
        public var visibility: UInt8
        public var sectionIndex: UInt16
    }

    public struct Relocation: Sendable, Hashable {
        public var offset: UInt64
        public var symbol: Int
        public var type: UInt32
        public var addend: Int64
    }

    public var header: ELFHeader
    /// All sections, the null section at index 0 included.
    public var sections: [Section]
    /// All symbols, the null symbol at index 0 included.
    public var symbols: [Symbol]
    public var firstGlobalSymbol: Int
    public var sectionHeaderOffset: UInt64

    public init(bytes: [UInt8]) throws {
        guard bytes.count >= 16, bytes[0..<4] == [0x7f, 0x45, 0x4c, 0x46] else {
            throw ELFError.malformed("not an ELF file")
        }
        let is64: Bool
        switch bytes[4] {
        case ELF.class32: is64 = false
        case ELF.class64: is64 = true
        default: throw ELFError.malformed("unknown ELF class \(bytes[4])")
        }
        let order: ByteOrder
        switch bytes[5] {
        case ELF.data2LSB: order = .little
        case ELF.data2MSB: order = .big
        default: throw ELFError.malformed("unknown ELF byte order \(bytes[5])")
        }
        let r = ByteReader(order: order, bytes: bytes)
        let word = is64 ? 8 : 4
        let type = try r.u16(16)
        let machine = try r.u16(18)
        let entry = try r.unsigned(at: 24, size: word)
        let shoff = try r.unsigned(at: 24 + 2 * word, size: word)
        let flagsAt = 24 + 3 * word
        let flags = try r.u32(flagsAt)
        let shentsize = Int(try r.u16(flagsAt + 10))
        let shnum = Int(try r.u16(flagsAt + 12))
        let shstrndx = Int(try r.u16(flagsAt + 14))
        var header = ELFHeader(is64: is64, order: order, type: type, machine: machine, flags: flags, entry: entry)
        header.osabi = bytes[7]
        self.header = header
        self.sectionHeaderOffset = shoff

        var raw: [(name: UInt32, section: Section)] = []
        for i in 0..<shnum {
            let o = Int(shoff) + i * shentsize
            let name = try r.u32(o)
            let stype = try r.u32(o + 4)
            let sflags = try r.unsigned(at: o + 8, size: word)
            let offset = try r.unsigned(at: o + 8 + 2 * word, size: word)
            let size = try r.unsigned(at: o + 8 + 3 * word, size: word)
            let link = try r.u32(o + 8 + 4 * word)
            let info = try r.u32(o + 12 + 4 * word)
            let align = try r.unsigned(at: o + 16 + 4 * word, size: word)
            let entsize = try r.unsigned(at: o + 16 + 5 * word, size: word)
            let data = stype == ELF.shtNOBITS || stype == ELF.shtNULL ? [] : try r.slice(Int(offset), Int(size))
            raw.append((name, Section(name: "", type: stype, flags: sflags, offset: offset, size: size, link: link,
                                      info: info, alignment: align, entrySize: entsize, data: data)))
        }
        guard shstrndx < raw.count else { throw ELFError.malformed("no section name table") }
        let names = raw[shstrndx].section.data
        sections = raw.map { entry in
            var s = entry.section
            s.name = ELFFile.string(names, at: Int(entry.name))
            return s
        }

        symbols = []
        firstGlobalSymbol = 0
        if let symtab = sections.first(where: { $0.type == ELF.shtSYMTAB }) {
            let strings = sections[Int(symtab.link)].data
            let sr = ByteReader(order: order, bytes: symtab.data)
            let size = is64 ? 24 : 16
            firstGlobalSymbol = Int(symtab.info)
            for i in 0..<(symtab.data.count / size) {
                let o = i * size
                let name: UInt32, value: UInt64, ssize: UInt64, info: UInt8, other: UInt8, shndx: UInt16
                if is64 {
                    name = try sr.u32(o); info = try sr.u8(o + 4); other = try sr.u8(o + 5); shndx = try sr.u16(o + 6)
                    value = try sr.u64(o + 8); ssize = try sr.u64(o + 16)
                } else {
                    name = try sr.u32(o); value = UInt64(try sr.u32(o + 4)); ssize = UInt64(try sr.u32(o + 8))
                    info = try sr.u8(o + 12); other = try sr.u8(o + 13); shndx = try sr.u16(o + 14)
                }
                symbols.append(Symbol(name: ELFFile.string(strings, at: Int(name)), value: value, size: ssize,
                                      type: info & 0xf, binding: info >> 4, visibility: other & 0x3, sectionIndex: shndx))
            }
        }
    }

    static func string(_ table: [UInt8], at offset: Int) -> String {
        guard offset < table.count else { return "" }
        let end = table[offset...].firstIndex(of: 0) ?? table.count
        return String(decoding: table[offset..<end], as: UTF8.self)
    }

    public func section(named name: String) -> Section? {
        sections.first { $0.name == name }
    }

    public func index(of name: String) -> Int? {
        sections.firstIndex { $0.name == name }
    }

    public func relocations(of section: Section) throws -> [Relocation] {
        let r = ByteReader(order: header.order, bytes: section.data)
        let size = header.is64 ? 24 : 12
        return try (0..<(section.data.count / size)).map { i in
            let o = i * size
            if header.is64 {
                let info = try r.u64(o + 8)
                return Relocation(offset: try r.u64(o), symbol: Int(info >> 32), type: UInt32(info & 0xffff_ffff),
                                  addend: Int64(bitPattern: try r.u64(o + 16)))
            }
            let info = try r.u32(o + 4)
            return Relocation(offset: UInt64(try r.u32(o)), symbol: Int(info >> 8), type: info & 0xff,
                              addend: Int64(Int32(bitPattern: try r.u32(o + 8))))
        }
    }

    /// The flag word and member indices of a `SHT_GROUP` section.
    public func group(_ section: Section) throws -> (flags: UInt32, members: [Int]) {
        let r = ByteReader(order: header.order, bytes: section.data)
        let words = try (0..<(section.data.count / 4)).map { try r.u32($0 * 4) }
        return (words.first ?? 0, words.dropFirst().map(Int.init))
    }

    public func notes(_ section: Section) throws -> [ELFNote] {
        let r = ByteReader(order: header.order, bytes: section.data)
        var notes: [ELFNote] = []
        var o = 0
        func up4(_ n: Int) -> Int { (n + 3) & ~3 }
        while o + 12 <= section.data.count {
            let namesz = Int(try r.u32(o)), descsz = Int(try r.u32(o + 4)), type = try r.u32(o + 8)
            let name = try r.slice(o + 12, namesz)
            let descAt = o + 12 + up4(namesz)
            let desc = try r.slice(descAt, descsz)
            notes.append(ELFNote(owner: ELFFile.string(name, at: 0), type: type, descriptor: desc))
            o = descAt + up4(descsz)
        }
        return notes
    }
}
