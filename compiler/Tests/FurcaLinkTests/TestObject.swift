import Crypto
@testable import FurcaLink
import UForkELF

/// A small object built directly, for cases that the compiler does not
/// produce: cycles, stale importers, duplicates, fixed tags.
struct TestObject {
    struct Section {
        var name: String
        var words: [UInt64]  // multiples of four
        var executable = false
        /// Relocations: word index, symbol (a name, or `.name` for a
        /// section of this object), type and addend.
        var relocations: [(word: Int, symbol: String, type: UForkRelocation, addend: Int64)] = []
        /// The COMDAT signature, for an atom.
        var group: String?
    }

    struct Symbol {
        var name: String
        var section: String?  // nil: absolute
        var value: UInt64 = 0
        var size: UInt64 = 0
        var binding = ELF.stbGLOBAL
        var type = ELF.sttFUNC
    }

    var module: String
    var format: WordFormat = .word64
    var language = "furca"
    var imports: [(name: String, hash: [UInt8])] = []
    var interfaceText = ""
    var sections: [Section] = []
    var symbols: [Symbol] = []
    /// Tag blocks: name, size and, for a fixed block, its base.
    var tags: [(name: String, size: UInt64, base: Int64?)] = []
    var aliases: [(symbol: String, target: String)] = []
    /// Imported names with a type: symbol and type.
    var typed: [(symbol: String, type: String)] = []

    var interfaceBody: [UInt8] {
        var w = FieldWriter(order: format.order)
        w.str(interfaceText)
        w.uleb(0)
        w.uleb(0)
        return w.bytes
    }

    var interfaceHash: [UInt8] { Array(SHA256.hash(data: interfaceBody)) }

    func bytes() -> [UInt8] {
        var elf = ELFWriter(header: format.header(type: ELF.etREL))
        var ids: [String: SectionID] = [:]
        var symbolIDs: [String: SymbolID] = [:]
        // Groups come first, as the compiler writes them; filled in below.
        var groupSlots: [(SectionID, Section)] = []
        for s in sections where s.group != nil {
            groupSlots.append((elf.add(ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                                  content: .bytes([]))), s))
        }
        for s in sections {
            var flags = ELF.shfALLOC | (s.executable ? ELF.shfEXECINSTR : 0)
            if s.group != nil { flags |= ELF.shfGROUP }
            ids[s.name] = elf.add(ELFSection(name: s.name, type: ELF.shtPROGBITS, flags: flags,
                                             alignment: UInt64(format.quadSize),
                                             content: .bytes(words(s.words))))
        }
        for s in symbols {
            let section: SymbolSection = s.section.map { .section(ids[$0]!) } ?? .absolute
            symbolIDs[s.name] = elf.add(ELFSymbol(name: s.name, value: s.value, size: s.size, type: s.type,
                                                  binding: s.binding, section: section))
        }
        for s in sections where s.group != nil && symbolIDs[s.group!] == nil {
            symbolIDs[s.group!] = elf.add(ELFSymbol(name: s.group!, size: UInt64(s.words.count * format.wordSize),
                                                    type: ELF.sttOBJECT, binding: ELF.stbWEAK,
                                                    section: .section(ids[s.name]!)))
        }
        for t in tags {
            let section: SymbolSection = t.base == nil ? .special(UFork.shnTags) : .absolute
            symbolIDs[t.name] = elf.add(ELFSymbol(name: t.name, value: UInt64(bitPattern: t.base ?? 0), size: t.size,
                                                  type: UFork.sttTags, binding: ELF.stbGLOBAL, section: section))
        }
        var relaIDs: [String: SectionID] = [:]
        for s in sections where !s.relocations.isEmpty {
            let entries = s.relocations.map { r -> ELFRelocation in
                let symbol: SymbolID
                if r.symbol.hasPrefix("."), let id = ids[r.symbol] {
                    symbol = elf.sectionSymbol(id)
                } else if let known = symbolIDs[r.symbol] {
                    symbol = known
                } else {
                    symbol = elf.add(ELFSymbol(name: r.symbol, type: ELF.sttNOTYPE, binding: ELF.stbGLOBAL,
                                               section: .undefined))
                    symbolIDs[r.symbol] = symbol
                }
                return ELFRelocation(offset: UInt64(r.word * format.wordSize), symbol: symbol,
                                     type: r.type.rawValue, addend: r.addend)
            }
            var rela = ELFSection(name: ".rela" + s.name, type: ELF.shtRELA,
                                  flags: ELF.shfINFOLINK | (s.group != nil ? ELF.shfGROUP : 0),
                                  alignment: 8, content: .relocations(target: ids[s.name]!, entries))
            rela.entrySize = 24
            relaIDs[s.name] = elf.add(rela)
        }
        for (slot, s) in groupSlots {
            let members = [ids[s.name]!] + (relaIDs[s.name].map { [$0] } ?? [])
            elf.replace(slot, with: ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                               content: .group(signature: symbolIDs[s.group!]!, flags: ELF.grpCOMDAT,
                                                               members: members)))
        }

        var note = FieldWriter(order: format.order)
        note.u8(0)
        note.str(module)
        note.str(language)
        note.str("test")
        note.raw([UInt8](repeating: 0, count: 32))
        elf.add(ELFSection(name: ".note.furca", type: ELF.shtNOTE, alignment: 4,
                           content: .notes([ELFNote(owner: UFork.noteOwner, type: UFork.ntModule,
                                                    descriptor: note.bytes)])))
        var imp = FieldWriter(order: format.order)
        imp.uleb(UInt64(imports.count))
        for i in imports {
            imp.str(i.name)
            imp.u8(0)
            imp.raw(i.hash)
        }
        imp.uleb(UInt64(typed.count))
        for t in typed {
            imp.str(t.symbol)
            imp.str(t.type)
        }
        imp.uleb(UInt64(aliases.count))
        for a in aliases {
            imp.str(a.symbol)
            imp.str(a.target)
        }
        elf.add(ELFSection(name: ".furca.imports", type: UFork.shtImports, content: .bytes(imp.bytes)))
        elf.add(ELFSection(name: ".furca.interface", type: UFork.shtInterface,
                           content: .bytes(interfaceHash + interfaceBody)))
        return elf.write()
    }

    private func words(_ ws: [UInt64]) -> [UInt8] {
        var out: [UInt8] = []
        for q in stride(from: 0, to: ws.count, by: 4) {
            out += format.bytes(Array(ws[q..<min(q + 4, ws.count)]))
        }
        return out
    }
}

/// Files in memory, for `CollectedObjects.collect`.
struct TestFiles {
    var files: [String: [UInt8]] = [:]

    mutating func add(_ o: TestObject, in directory: String = "build") {
        files[directory + "/" + CollectedObjects.relativePath(of: o.module)] = o.bytes()
    }

    func collect(_ root: String, search: [String] = ["build"], format: WordFormat = .word64) throws(LinkErrors)
        -> CollectedObjects {
        try CollectedObjects.collect(root: root, search: search, format: format) { files[$0] }
    }
}

let instrT = ReservedQuad.instrT.rawValue
let undefWord = ReservedQuad.undef.rawValue

func fixnum(_ n: Int64, _ format: WordFormat = .word64) -> UInt64 {
    try! format.encode(.fixnum(n))
}

/// `[#instr_t, end, commit, #?]`.
let endCommit: [UInt64] = [instrT, fixnum(15), fixnum(1), undefWord]


