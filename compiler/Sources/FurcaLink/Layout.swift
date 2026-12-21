import UForkELF

/// Object format §6 step 5: the sections that the root reaches.
public struct KeptSections: Sendable {
    /// The kept sections, in layout order.
    public var sections: [SectionRef]
    /// The kept section that first referred to each kept section; nil for
    /// the root's own section.
    public var referrer: [SectionRef: SectionRef]
    /// The section of the root, `boot`.
    public var root: SectionRef
    public var rootOffset: UInt64

    public func contains(_ ref: SectionRef) -> Bool { referrer[ref] != nil || ref == root }

    /// Keeps the section that defines `<rootModule>::boot` and, repeatedly,
    /// every section that a relocation of a kept section refers to.
    public static func collect(_ table: SymbolTable, rootModule: String) throws(LinkErrors) -> KeptSections {
        let name = rootModule + "::boot"
        guard case .quad(let root, let rootOffset) = table.lookup(name) else {
            throw LinkErrors([LinkError("the root module \(rootModule) has no boot")])
        }
        var referrer: [SectionRef: SectionRef] = [:]
        var kept: Set<SectionRef> = [root]
        var work = [root]
        var errors: [LinkError] = []
        while let section = work.popLast() {
            let object = table.collection.objects[section.object]
            for r in object.relocations[section.section] ?? [] {
                guard let target = table.resolve(object: section.object, symbol: r.symbol) else {
                    errors.append(LinkError("\(object.path): a relocation of \(object.file.sections[section.section].name) "
                                            + "refers to the symbol \(r.symbol), which does not resolve"))
                    continue
                }
                guard case .quad(let ref, _) = target else { continue }
                if table.discarded.contains(ref) {
                    errors.append(LinkError("\(object.path): \(object.file.sections[section.section].name) refers to "
                                            + "a discarded copy of a group"))
                    continue
                }
                if kept.insert(ref).inserted {
                    referrer[ref] = section
                    work.append(ref)
                }
            }
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
        return KeptSections(sections: kept.sorted(), referrer: referrer, root: root, rootOffset: rootOffset)
    }
}

/// Object format §6 steps 6 and 7: the ROM of the image.
public struct LaidOut: Sendable {
    public var format: WordFormat
    /// The first quad of each kept section.
    public var address: [SectionRef: UInt64]
    /// The size of the ROM in quads.
    public var quads: UInt64
    /// The ROM, from quad 0, relocated.
    public var rom: [UInt8]
    /// The quad of the root.
    public var entry: UInt64

    /// The first quad after the reserved quads and the entry.
    public static let firstSectionQuad: UInt64 = 17

    public static func layOut(_ table: SymbolTable, kept: KeptSections, format: WordFormat) throws(LinkErrors)
        -> LaidOut {
        let q = UInt64(format.quadSize)
        var address: [SectionRef: UInt64] = [:]
        var next = firstSectionQuad
        var errors: [LinkError] = []
        for ref in kept.sections {
            let object = table.collection.objects[ref.object]
            let section = object.file.sections[ref.section]
            guard object.isQuadSection(ref.section), section.size % q == 0 else {
                errors.append(LinkError("\(object.path): \(section.name) is kept but is not a section of whole quads"))
                continue
            }
            address[ref] = next
            next += section.size / q
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
        let entry = address[kept.root]! + kept.rootOffset / q

        var out = LaidOut(format: format, address: address, quads: next, rom: [], entry: entry)
        guard next <= format.romLimit else {
            throw LinkErrors([LinkError("the image needs \(next) quads; \(format.name) reach \(format.romLimit)")])
        }
        out.rom.reserveCapacity(Int(next * q))
        do {
            for quad in reservedROM() { out.rom += format.bytes(try quad.map(format.encode)) }
            let entryQuad: [UForkWord] = [.rom(ReservedQuad.instrT.rawValue), .fixnum(UForkOpcode.codes["dup"]!),
                                          .fixnum(0), .rom(entry)]
            out.rom += format.bytes(try entryQuad.map(format.encode))
        } catch {
            throw LinkErrors([LinkError("the entry quad does not fit: \(error)")])
        }

        for ref in kept.sections {
            let object = table.collection.objects[ref.object]
            var bytes = object.file.sections[ref.section].data
            for r in object.relocations[ref.section] ?? [] {
                do {
                    try out.apply(r, to: &bytes, of: ref, table: table)
                } catch {
                    errors.append(error)
                }
            }
            out.rom += bytes
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
        return out
    }

    /// The reserved quads 0 to 15, as uFork's machines build them.
    static func reservedROM() -> [[UForkWord]] {
        let undef = UForkWord.undef
        func ref(_ r: ReservedQuad) -> UForkWord { .rom(r.rawValue) }
        func type(_ arity: UForkWord) -> [UForkWord] { [ref(.typeT), arity, undef, undef] }
        let literal = [undef, undef, undef, undef]
        return [
            literal, literal, literal, literal,
            [ref(.pairT), ref(.nil_), ref(.nil_), undef],  // EMPTY_DQ
            type(.fixnum(1)), type(undef), type(.fixnum(3)), type(.fixnum(2)),  // type, fixnum, sponsor, actor
            type(.fixnum(2)), type(.fixnum(2)), type(.fixnum(3)), type(.fixnum(2)),  // proxy, stub, instr, pair
            type(.fixnum(3)), type(.fixnum(-1)), type(.fixnum(0)),  // dict, fwd_ref, free
        ]
    }

    /// Applies one relocation (object format §4.2) to the bytes of `section`.
    func apply(_ r: ELFFile.Relocation, to bytes: inout [UInt8], of section: SectionRef,
               table: SymbolTable) throws(LinkError) {
        let object = table.collection.objects[section.object]
        let sectionName = object.file.sections[section.section].name
        let symbolName = object.file.symbols[r.symbol].name
        func fail(_ why: String) -> LinkError {
            let symbol = symbolName.isEmpty ? "" : " against \(symbolName)"
            return LinkError("\(object.path): the relocation at 0x\(String(r.offset, radix: 16)) of \(sectionName)"
                             + "\(symbol): \(why)")
        }
        guard let type = UForkRelocation(rawValue: r.type) else { throw fail("unknown type \(r.type)") }
        if type == .none { return }
        let width = type.size
        let isValue = [.value16, .value32, .value64].contains(type)
        let isTag = [.tag16, .tag32, .tag64].contains(type)
        if (isValue || isTag), width != format.wordSize {
            throw fail("a \(width * 8)-bit relocation in an image of \(format.name)")
        }
        guard r.offset + UInt64(width) <= UInt64(bytes.count) else { throw fail("past the end of the section") }
        guard let target = table.resolve(object: section.object, symbol: r.symbol) else {
            throw fail("the symbol does not resolve")
        }
        let q = Int64(format.quadSize)
        var word: UInt64
        switch target {
        case .quad(let ref, let offset):
            guard let quad = address[ref] else { throw fail("the section it refers to is not kept") }
            let byte = Int64(quad) * q + Int64(offset) + r.addend
            if isTag { throw fail("a tag relocation refers to a quad") }
            if isValue {
                guard byte % q == 0, byte >= 0, byte < Int64(quads) * q else {
                    throw fail("the address 0x\(String(byte, radix: 16)) is not a quad of the image")
                }
                word = UInt64(byte / q)
            } else {
                word = UInt64(bitPattern: byte)
            }
        case .absolute(let value):
            if isTag { throw fail("a tag relocation refers to an absolute symbol") }
            if isValue {
                guard r.addend == 0 else { throw fail("an absolute symbol with the addend \(r.addend)") }
                word = value
            } else {
                word = value &+ UInt64(bitPattern: r.addend)
            }
        case .tags(let b):
            let n = table.blocks[b].base + r.addend
            if isValue { throw fail("a value relocation refers to a tag block") }
            if isTag {
                do {
                    word = try format.encode(.fixnum(n))
                } catch {
                    throw fail("the tag \(n) does not fit the fixnums of \(format.name)")
                }
            } else {
                word = UInt64(bitPattern: n)
            }
        }
        // Write the word in the byte order of the format.
        let at = Int(r.offset)
        for i in 0..<width {
            let shift = format.order == .little ? i * 8 : (width - 1 - i) * 8
            bytes[at + i] = UInt8(truncatingIfNeeded: word >> UInt64(shift))
        }
    }
}
