import Crypto
import UForkELF

/// Bytes in one byte order.
struct Output {
    let order: ByteOrder
    var bytes: [UInt8] = []

    mutating func unsigned(_ v: UInt64, _ size: Int) {
        for i in 0..<size {
            let shift = order == .little ? i * 8 : (size - 1 - i) * 8
            bytes.append(UInt8(truncatingIfNeeded: v >> UInt64(shift)))
        }
    }

    mutating func u8(_ v: UInt64) { unsigned(v, 1) }
    mutating func u16(_ v: UInt64) { unsigned(v, 2) }
    mutating func u32(_ v: UInt64) { unsigned(v, 4) }
    mutating func u64(_ v: UInt64) { unsigned(v, 8) }
    /// An address, offset or size: 4 bytes in ELFCLASS32, 8 in ELFCLASS64.
    mutating func addr(_ v: UInt64, _ is64: Bool) { unsigned(v, is64 ? 8 : 4) }
    mutating func append(_ b: [UInt8]) { bytes += b }
    mutating func zeros(_ n: Int) { bytes += [UInt8](repeating: 0, count: n) }
    mutating func align(_ a: Int) { while bytes.count % a != 0 { bytes.append(0) } }

    /// A note: owner with its NUL, padded to 4, descriptor, padded to 4.
    mutating func note(_ owner: String, _ type: UInt32, _ descriptor: [UInt8]) {
        let name = Array(owner.utf8) + [0]
        u32(UInt64(name.count))
        u32(UInt64(descriptor.count))
        u32(UInt64(type))
        append(name)
        align(4)
        append(descriptor)
        align(4)
    }
}

/// A symbol of a debug image: its name, address or value, size, binding
/// and type, and whether it is absolute.
public struct ImageSymbol: Equatable, Sendable {
    public var name: String
    public var value: UInt64
    public var size: UInt64
    public var binding: UInt8
    public var type: UInt8
    public var absolute: Bool
}

/// Object format §7: writes an image.
///
/// The layout, which the Furca linker reproduces byte for byte:
/// ELF header; the program headers `PT_LOAD` and `PT_NOTE`; the segment at
/// the first multiple of *Q*; the notes `.note.gnu.build-id` and
/// `.note.furca` right after it; in a debug image `.symtab`, aligned to the
/// size of an address, and `.strtab`; `.shstrtab`; the section headers,
/// aligned to the size of an address. The sections are, in order: the null
/// section, `.rom`, `.note.gnu.build-id`, `.note.furca`, in a debug image
/// `.symtab` and `.strtab`, and `.shstrtab`.
public enum ImageWriter {
    public static let ntGNUBuildID: UInt32 = 3
    /// `NT_FURCA_TARGET` machines (object format §7.3).
    public static func machine(_ target: LinkRequest.Target) -> UInt8 {
        switch target { case .js: 0; case .rust: 1; case .fpga: 2; case .os: 3 }
    }

    /// The descriptors of `.note.furca`: the target, then the devices.
    static func furcaNotes(_ request: LinkRequest, order: ByteOrder) -> (target: [UInt8], devices: [UInt8]) {
        var target = Output(order: order)
        target.u8(UInt64(machine(request.target)))
        target.u8(request.profile == .debug ? 0 : 1)
        target.u16(0)
        target.u32(UInt64(request.rom ?? 0xFFFF_FFFF))
        var devices = Output(order: order)
        for key in request.devices { devices.u32(UInt64(UInt32(bitPattern: key))) }
        return (target.bytes, devices.bytes)
    }

    /// The build id (object format §7.3): SHA-256 of `EI_DATA`, `e_machine`
    /// and `e_flags` as the header stores them, the descriptors of the notes
    /// in `.note.furca`, and the segment.
    static func buildID(format: WordFormat, notes: (target: [UInt8], devices: [UInt8]), segment: [UInt8]) -> [UInt8] {
        var covered = Output(order: format.order)
        covered.u8(format.order == .little ? UInt64(ELF.data2LSB) : UInt64(ELF.data2MSB))
        covered.u16(UInt64(UFork.machine))
        covered.u32(UInt64(format.flags))
        covered.append(notes.target)
        covered.append(notes.devices)
        var hash = SHA256()
        hash.update(data: covered.bytes)
        hash.update(data: segment)
        return Array(hash.finalize())
    }

    public static func write(_ laid: LaidOut, request: LinkRequest, symbols: [ImageSymbol]) -> [UInt8] {
        let format = laid.format
        let is64 = format.is64
        let q = format.quadSize
        let ehsize = is64 ? 64 : 52, phentsize = is64 ? 56 : 32, shentsize = is64 ? 64 : 40
        let addrSize = is64 ? 8 : 4
        let debug = request.profile == .debug

        let furca = furcaNotes(request, order: format.order)
        var notes = Output(order: format.order)
        notes.note("GNU", ntGNUBuildID, buildID(format: format, notes: furca, segment: laid.rom))
        let buildIDSize = notes.bytes.count
        notes.note(UFork.noteOwner, UFork.ntTarget, furca.target)
        notes.note(UFork.noteOwner, UFork.ntDevices, furca.devices)

        let phoff = ehsize
        let segmentOffset = (phoff + 2 * phentsize + q - 1) / q * q
        let notesOffset = segmentOffset + laid.rom.count

        var out = Output(order: format.order)
        // ELF header.
        out.append([0x7f, 0x45, 0x4c, 0x46, is64 ? ELF.class64 : ELF.class32,
                    format.order == .little ? ELF.data2LSB : ELF.data2MSB, 1, 0])
        out.zeros(8)
        out.u16(UInt64(ELF.etEXEC))
        out.u16(UInt64(UFork.machine))
        out.u32(1)
        out.addr(UInt64(16 * q), is64)  // e_entry: the entry quad
        out.addr(UInt64(phoff), is64)
        let shoffAt = out.bytes.count
        out.addr(0, is64)  // e_shoff, set below
        out.u32(UInt64(format.flags))
        out.u16(UInt64(ehsize))
        out.u16(UInt64(phentsize))
        out.u16(2)
        out.u16(UInt64(shentsize))
        let sectionCount = debug ? 7 : 5
        out.u16(UInt64(sectionCount))
        out.u16(UInt64(sectionCount - 1))  // .shstrtab is last

        // Program headers.
        func programHeader(_ type: UInt32, _ flags: UInt32, _ offset: Int, _ size: Int, _ align: Int) {
            out.u32(UInt64(type))
            if is64 { out.u32(UInt64(flags)) }
            out.addr(UInt64(offset), is64)
            out.addr(0, is64)  // p_vaddr
            out.addr(0, is64)  // p_paddr
            out.addr(UInt64(size), is64)
            out.addr(UInt64(size), is64)
            if !is64 { out.u32(UInt64(flags)) }
            out.addr(UInt64(align), is64)
        }
        programHeader(1, 0x5, segmentOffset, laid.rom.count, q)  // PT_LOAD, PF_R | PF_X
        programHeader(4, 0x4, notesOffset, notes.bytes.count, 4)  // PT_NOTE, PF_R
        out.zeros(segmentOffset - out.bytes.count)
        out.append(laid.rom)
        out.append(notes.bytes)

        // Section names.
        var shstrtab: [UInt8] = [0]
        func name(_ n: String) -> UInt64 {
            let at = shstrtab.count
            shstrtab += Array(n.utf8) + [0]
            return UInt64(at)
        }
        let nRom = name(".rom"), nBuildID = name(".note.gnu.build-id"), nFurca = name(".note.furca")
        var nSymtab: UInt64 = 0, nStrtab: UInt64 = 0
        if debug {
            nSymtab = name(".symtab")
            nStrtab = name(".strtab")
        }
        let nShstrtab = name(".shstrtab")

        // Symbols: the null symbol, the local ones, then the others.
        var symtabOffset = 0, symtabSize = 0, strtabOffset = 0, strtabSize = 0, firstGlobal = 1
        let symentsize = is64 ? 24 : 16
        if debug {
            var strtab: [UInt8] = [0]
            var symtab = Output(order: format.order)
            symtab.zeros(symentsize)
            let ordered = symbols.filter { $0.binding == ELF.stbLOCAL } + symbols.filter { $0.binding != ELF.stbLOCAL }
            firstGlobal = 1 + symbols.filter { $0.binding == ELF.stbLOCAL }.count
            for s in ordered {
                let nameAt = UInt64(strtab.count)
                strtab += Array(s.name.utf8) + [0]
                let info = UInt64(s.binding << 4 | (s.type & 0xf))
                let shndx = UInt64(s.absolute ? ELF.shnABS : 1)  // section 1 is .rom
                if is64 {
                    symtab.u32(nameAt); symtab.u8(info); symtab.u8(0); symtab.u16(shndx)
                    symtab.u64(s.value); symtab.u64(s.size)
                } else {
                    symtab.u32(nameAt); symtab.u32(s.value); symtab.u32(s.size)
                    symtab.u8(info); symtab.u8(0); symtab.u16(shndx)
                }
            }
            out.align(addrSize)
            symtabOffset = out.bytes.count
            symtabSize = symtab.bytes.count
            out.append(symtab.bytes)
            strtabOffset = out.bytes.count
            strtabSize = strtab.count
            out.append(strtab)
        }
        let shstrtabOffset = out.bytes.count
        out.append(shstrtab)
        out.align(addrSize)
        let shoff = out.bytes.count

        func sectionHeader(_ name: UInt64, _ type: UInt32, _ flags: UInt64, _ offset: Int, _ size: Int,
                           link: UInt32 = 0, info: UInt32 = 0, align: Int, entsize: Int = 0) {
            out.u32(name)
            out.u32(UInt64(type))
            out.addr(flags, is64)
            out.addr(0, is64)  // sh_addr: .rom is at 0, the others are not loaded
            out.addr(UInt64(offset), is64)
            out.addr(UInt64(size), is64)
            out.u32(UInt64(link))
            out.u32(UInt64(info))
            out.addr(UInt64(align), is64)
            out.addr(UInt64(entsize), is64)
        }
        out.zeros(shentsize)
        sectionHeader(nRom, ELF.shtPROGBITS, ELF.shfALLOC | ELF.shfEXECINSTR, segmentOffset, laid.rom.count, align: q)
        sectionHeader(nBuildID, ELF.shtNOTE, 0, notesOffset, buildIDSize, align: 4)
        sectionHeader(nFurca, ELF.shtNOTE, 0, notesOffset + buildIDSize, notes.bytes.count - buildIDSize, align: 4)
        if debug {
            sectionHeader(nSymtab, ELF.shtSYMTAB, 0, symtabOffset, symtabSize, link: 5, info: UInt32(firstGlobal),
                          align: addrSize, entsize: symentsize)
            sectionHeader(nStrtab, ELF.shtSTRTAB, 0, strtabOffset, strtabSize, align: 1)
        }
        sectionHeader(nShstrtab, ELF.shtSTRTAB, 0, shstrtabOffset, shstrtab.count, align: 1)

        // e_shoff.
        var shoffBytes = Output(order: format.order)
        shoffBytes.addr(UInt64(shoff), is64)
        out.bytes.replaceSubrange(shoffAt..<(shoffAt + addrSize), with: shoffBytes.bytes)
        return out.bytes
    }
}
