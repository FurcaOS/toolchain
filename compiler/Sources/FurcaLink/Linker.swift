import UForkELF

/// The stage-0 linker (linker-bootstrap spec): static images of 64-bit
/// words, as object format §6 and §7 specify.
public enum Linker {
    /// What stage 0 links: static images for `os`.
    public static func checkSupported(_ request: LinkRequest) throws(LinkErrors) {
        var errors: [LinkError] = []
        if request.kind != .image {
            errors.append(LinkError("stage 0 links static os images only, not 'kind \(request.kind.rawValue)'",
                                    unsupported: true))
        }
        if request.target != .os {
            errors.append(LinkError("stage 0 links static os images only, not 'target \(request.target.rawValue)'",
                                    unsupported: true))
        }
        if !request.libraries.isEmpty {
            errors.append(LinkError("stage 0 links static os images only, without 'library'", unsupported: true))
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
    }

    /// Links the image that `request` asks for; `read` gives the bytes of a
    /// file, or nil if there is none.
    public static func link(_ request: LinkRequest, read: (String) -> [UInt8]?) throws(LinkErrors) -> [UInt8] {
        try checkSupported(request)
        let format = WordFormat.word64
        guard let root = request.root else { throw LinkErrors([LinkError("the request has no root")]) }
        let collection = try CollectedObjects.collect(root: root, search: request.search, format: format, read: read)
        var table = try SymbolTable(collection)
        try table.placeTags()
        let kept = try KeptSections.collect(table, rootModule: root)
        let laid = try LaidOut.layOut(table, kept: kept, format: format)
        try ImageChecks.run(laid, table: table, rom: request.rom)
        let symbols = request.profile == .debug ? imageSymbols(table, kept: kept, laid: laid) : []
        return ImageWriter.write(laid, request: request, symbols: symbols)
    }

    /// The symbols of a debug image (object format §7.1): those defined in
    /// kept sections, at their addresses in `.rom`, the absolute symbols of
    /// objects with a kept section, and the tag blocks with their bases.
    /// Objects in layout order, each object's symbols in the order of its
    /// symbol table; an atom once, from the copy that is kept.
    static func imageSymbols(_ table: SymbolTable, kept: KeptSections, laid: LaidOut) -> [ImageSymbol] {
        let q = UInt64(laid.format.quadSize)
        var out: [ImageSymbol] = []
        var blocksDone: Set<Int> = []
        let objectsWithKept = Set(kept.sections.map(\.object))
        for (o, object) in table.collection.objects.enumerated() {
            for (i, s) in object.file.symbols.enumerated() where i > 0 && !s.name.isEmpty {
                if s.type == ELF.sttSECTION || s.sectionIndex == ELF.shnUNDEF { continue }
                if s.type == UFork.sttTags {
                    guard case .tags(let b) = table.resolve(object: o, symbol: i), blocksDone.insert(b).inserted
                    else { continue }
                    out.append(ImageSymbol(name: s.name, value: UInt64(bitPattern: table.blocks[b].base),
                                           size: s.size, binding: s.binding, type: UFork.sttTags, absolute: true))
                    continue
                }
                if s.sectionIndex == ELF.shnABS {
                    if objectsWithKept.contains(o) {
                        out.append(ImageSymbol(name: s.name, value: s.value, size: s.size, binding: s.binding,
                                               type: s.type, absolute: true))
                    }
                    continue
                }
                guard let section = object.section(of: s) else { continue }
                let ref = SectionRef(object: o, section: section)
                guard let quad = laid.address[ref] else { continue }  // dropped or discarded
                out.append(ImageSymbol(name: s.name, value: quad * q + s.value, size: s.size, binding: s.binding,
                                       type: s.type, absolute: false))
            }
        }
        return out
    }
}
