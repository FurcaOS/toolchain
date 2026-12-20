import Crypto
import FurcaIR
import UForkELF

extension ObjectWriter {
    private struct Placed {
        var text: SectionID?
        var rodata: SectionID?
    }

    func isAtom(_ declaration: Declaration) -> Bool {
        declaration.name.hasPrefix("#")
    }

    func isExported(_ name: String) -> Bool {
        module.exports.contains(name) || module.exports.contains(Self.declarationName(of: name))
    }

    /// The exported definitions whose value is an import, as alias and target.
    func aliases() -> [(symbol: String, target: String)] {
        module.definitions.compactMap { definition in
            guard isExported(definition.name), case .symbol(let target, _, false)? = definitionWord[definition.name] else {
                return nil
            }
            return ("\(self_)::\(definition.name)", target)
        }
    }

    mutating func emit() throws -> [UInt8] {
        let format = options.format
        let q = format.quadSize
        var elf = ELFWriter(header: format.header(type: ELF.etREL))

        // COMDAT groups first, filled in once their members exist.
        let groupDeclarations = declarations.indices.filter { isAtom(declarations[$0]) }
        var groupSections: [Int: SectionID] = [:]
        for d in groupDeclarations {
            groupSections[d] = elf.add(ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                                  content: .group(signature: SymbolID(index: 0), flags: ELF.grpCOMDAT, members: [])))
        }

        // Sections of quads, without relocations yet.
        var placed: [Placed] = Array(repeating: Placed(), count: declarations.count)
        var relaSlots: [(declaration: Int, text: Bool, id: SectionID)] = []
        for (d, declaration) in declarations.enumerated() {
            let group: UInt64 = isAtom(declaration) ? ELF.shfGROUP : 0
            for text in [true, false] {
                let quads = text ? declaration.text : declaration.rodata
                guard !quads.isEmpty else { continue }
                let name = (text ? ".text." : ".rodata.") + declaration.name
                let flags = ELF.shfALLOC | (text ? ELF.shfEXECINSTR : 0) | group
                var bytes: [UInt8] = []
                for quad in quads {
                    bytes += format.bytes(try quad.map { word in
                        guard case .direct(let w) = word else { return 0 }
                        do { return try format.encode(w) } catch { throw WriteError.word("\(w) in \(name)") }
                    })
                }
                let id = elf.add(ELFSection(name: name, type: ELF.shtPROGBITS, flags: flags, alignment: UInt64(q), content: .bytes(bytes)))
                if text { placed[d].text = id } else { placed[d].rodata = id }
                if quads.contains(where: { $0.contains { if case .direct = $0 { false } else { true } } }) {
                    let rela = elf.add(ELFSection(name: ".rela" + name, type: ELF.shtRELA, flags: ELF.shfINFOLINK | group,
                                                  alignment: format.is64 ? 8 : 4, content: .relocations(target: id, [])))
                    relaSlots.append((d, text, rela))
                }
            }
        }

        func section(of location: Location) -> SectionID {
            (location.text ? placed[location.declaration].text : placed[location.declaration].rodata)!
        }

        // Symbols.
        var symbolsByName: [String: SymbolID] = [:]
        var sized: [(SymbolID, SectionID, UInt64)] = []
        for definition in module.definitions {
            let name = "\(self_)::\(definition.name)"
            let exported = isExported(definition.name)
            let hidden = options.interface.hidden.contains(definition.name)
            let global = exported || hidden
            guard global || options.profile == .debug else { continue }
            let binding = global ? ELF.stbGLOBAL : ELF.stbLOCAL
            let visibility = hidden && !exported ? ELF.stvHIDDEN : ELF.stvDEFAULT
            switch definitionWord[definition.name] {
            case .local(let location)?:
                let sectionID = section(of: location)
                let id = elf.add(ELFSymbol(name: name, value: UInt64(location.index * q), type: location.text ? ELF.sttFUNC : ELF.sttOBJECT,
                                           binding: binding, visibility: visibility, section: .section(sectionID)))
                symbolsByName[name] = id
                sized.append((id, sectionID, UInt64(location.index * q)))
            case .direct(let w)?:
                let value = try format.encode(w)
                symbolsByName[name] = elf.add(ELFSymbol(name: name, value: value, type: ELF.sttOBJECT, binding: binding,
                                                        visibility: visibility, section: .absolute))
            default:
                break
            }
        }
        for block in module.tagBlocks {
            let name = "\(self_)::\(block.name)"
            let section: SymbolSection = block.fixedBase == nil ? .special(UFork.shnTags) : .absolute
            let value = UInt64(bitPattern: Int64(block.fixedBase ?? 0))
            symbolsByName[name] = elf.add(ELFSymbol(name: name, value: value, size: UInt64(block.members.count),
                                                    type: UFork.sttTags, binding: ELF.stbGLOBAL, section: section))
        }
        for d in groupDeclarations {
            let sectionID = placed[d].rodata!
            let size = UInt64(declarations[d].rodata.count * q)
            let id = elf.add(ELFSymbol(name: declarations[d].name, size: size, type: ELF.sttOBJECT, binding: ELF.stbWEAK,
                                       section: .section(sectionID)))
            symbolsByName[declarations[d].name] = id
            var members = [sectionID]
            if let rela = relaSlots.first(where: { $0.declaration == d }) { members.append(rela.id) }
            elf.replace(groupSections[d]!, with: ELFSection(name: ".group", type: ELF.shtGROUP, alignment: 4,
                                                            content: .group(signature: id, flags: ELF.grpCOMDAT, members: members)))
        }
        // Sizes: up to the next symbol in the section, or its end.
        for (id, sectionID, value) in sized {
            let end = sized.filter { $0.1 == sectionID && $0.2 > value }.map(\.2).min()
                ?? UInt64(elf.sections[sectionID.index - 1].byteCount)
            elf.setSize(of: id, end - value)
        }

        // Relocations.
        for slot in relaSlots {
            let quads = slot.text ? declarations[slot.declaration].text : declarations[slot.declaration].rodata
            let target = (slot.text ? placed[slot.declaration].text : placed[slot.declaration].rodata)!
            var entries: [ELFRelocation] = []
            for (qi, quad) in quads.enumerated() {
                for (fi, word) in quad.enumerated() {
                    let offset = UInt64(qi * q + fi * format.wordSize)
                    switch word {
                    case .direct:
                        continue
                    case .local(let location):
                        entries.append(ELFRelocation(offset: offset, symbol: elf.sectionSymbol(section(of: location)),
                                                     type: format.valueRelocation.rawValue, addend: Int64(location.index * q)))
                    case .symbol(let name, let addend, let tag):
                        let id: SymbolID
                        if let known = symbolsByName[name] {
                            id = known
                        } else {
                            id = elf.add(ELFSymbol(name: name, type: ELF.sttNOTYPE, binding: ELF.stbGLOBAL, section: .undefined))
                            symbolsByName[name] = id
                        }
                        let type = tag ? format.tagRelocation : format.valueRelocation
                        entries.append(ELFRelocation(offset: offset, symbol: id, type: type.rawValue, addend: addend))
                    }
                }
            }
            var section = elf.sections[slot.id.index - 1]
            section.content = .relocations(target: target, entries)
            elf.replace(slot.id, with: section)
        }

        // Undefined symbols of exported aliases' targets, so that the linker sees them.
        for alias in aliases() where symbolsByName[alias.target] == nil {
            symbolsByName[alias.target] = elf.add(ELFSymbol(name: alias.target, type: ELF.sttNOTYPE, binding: ELF.stbGLOBAL, section: .undefined))
        }

        elf.add(ELFSection(name: ".note.furca", type: ELF.shtNOTE, alignment: 4,
                           content: .notes([ELFNote(owner: UFork.noteOwner, type: UFork.ntModule, descriptor: moduleNote())])))
        elf.add(ELFSection(name: ".furca.imports", type: UFork.shtImports, content: .bytes(importsSection())))
        let order = format.order
        elf.add(ELFSection(name: ".furca.interface", type: UFork.shtInterface,
                           content: .bytes(options.interface.hash(order: order) + options.interface.body(order: order))))
        return elf.write()
    }

    /// The descriptor of `NT_FURCA_MODULE` (object format §5.5).
    func moduleNote() -> [UInt8] {
        var w = FieldWriter(order: options.format.order)
        w.u8(options.profile.code)
        w.str(options.moduleName)
        w.str(options.language)
        w.str(options.producer)
        w.raw(Array(SHA256.hash(data: Array(options.source.utf8))))
        return w.bytes
    }

    /// The content of `.furca.imports` (object format §5.6).
    func importsSection() -> [UInt8] {
        var w = FieldWriter(order: options.format.order)
        let modules = module.imports.map { entry in
            options.imports[entry.name] ?? ObjectImport(name: entry.src, isSrc: Self.isSrc(entry.src))
        }
        w.uleb(UInt64(modules.count))
        for m in modules {
            w.str(m.name)
            w.u8(m.isSrc ? 1 : 0)
            w.raw(m.interfaceHash)
        }
        w.uleb(UInt64(options.typedImports.count))
        for t in options.typedImports {
            w.str(t.symbol)
            w.str(t.type)
        }
        let aliases = aliases()
        w.uleb(UInt64(aliases.count))
        for a in aliases {
            w.str(a.symbol)
            w.str(a.target)
        }
        return w.bytes
    }

    /// Whether an import names a src string rather than a package path.
    static func isSrc(_ name: String) -> Bool {
        name.contains("/") || name.contains(":")
    }
}

extension ELFSection {
    var byteCount: Int {
        if case .bytes(let b) = content { return b.count }
        return 0
    }
}
