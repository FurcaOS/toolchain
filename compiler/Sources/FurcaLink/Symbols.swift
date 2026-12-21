import UForkELF

/// A section of a collected object.
public struct SectionRef: Hashable, Comparable, Sendable {
    public var object: Int
    public var section: Int

    public static func < (a: SectionRef, b: SectionRef) -> Bool {
        (a.object, a.section) < (b.object, b.section)
    }
}

/// What a symbol stands for once it is resolved.
public enum Resolved: Equatable, Sendable {
    /// A position in a section of quads.
    case quad(SectionRef, offset: UInt64)
    /// An absolute symbol: a word of the target.
    case absolute(UInt64)
    /// A tag block, by its index in `SymbolTable.blocks`.
    case tags(Int)
}

/// A tag block (object format §5.3).
public struct TagBlock: Equatable, Sendable {
    public var name: String
    public var object: Int
    public var size: Int64
    /// The base of a fixed block; for a placed block, set by `placeTags`.
    public var base: Int64
    public var fixed: Bool
}

/// Object format §6 steps 3 and 4: definitions, aliases, COMDAT groups and
/// tag blocks.
public struct SymbolTable: Sendable {
    public let collection: CollectedObjects
    /// The global and weak definitions by name.
    public private(set) var definitions: [String: Resolved] = [:]
    /// Where each global definition came from, for messages.
    private var definedIn: [String: Int] = [:]
    public private(set) var aliases: [String: String] = [:]
    public private(set) var blocks: [TagBlock] = []
    /// The tag block of each tag symbol, by object and symbol index.
    private var blockOf: [SectionlessSymbol: Int] = [:]
    /// The sections of discarded COMDAT copies.
    public private(set) var discarded: Set<SectionRef> = []
    /// The kept copy of each group, by signature.
    public private(set) var groups: [String: Int] = [:]

    private struct SectionlessSymbol: Hashable {
        var object: Int
        var symbol: Int
    }

    public init(_ collection: CollectedObjects) throws(LinkErrors) {
        self.collection = collection
        var errors: [LinkError] = []

        // COMDAT groups: the first object in layout order keeps its copy.
        for (o, object) in collection.objects.enumerated() {
            for group in object.groups where group.flags & ELF.grpCOMDAT != 0 {
                if groups[group.signature] == nil {
                    groups[group.signature] = o
                } else {
                    discarded.insert(SectionRef(object: o, section: group.section))
                    for m in group.members { discarded.insert(SectionRef(object: o, section: m)) }
                }
            }
        }

        // Definitions and tag blocks.
        for (o, object) in collection.objects.enumerated() {
            for (i, symbol) in object.file.symbols.enumerated() where i > 0 {
                if symbol.type == UFork.sttTags {
                    if symbol.sectionIndex == ELF.shnUNDEF { continue }
                    let fixed = symbol.sectionIndex == ELF.shnABS
                    guard fixed || symbol.sectionIndex == UFork.shnTags else {
                        errors.append(LinkError("\(object.path): the tag block \(symbol.name) has the section "
                                                + "index \(symbol.sectionIndex)"))
                        continue
                    }
                    if symbol.binding != ELF.stbLOCAL, let other = definedIn[symbol.name] {
                        errors.append(duplicate(symbol.name, other, o))
                        continue
                    }
                    let block = TagBlock(name: symbol.name, object: o, size: Int64(symbol.size),
                                         base: fixed ? Int64(bitPattern: symbol.value) : 0, fixed: fixed)
                    blocks.append(block)
                    blockOf[SectionlessSymbol(object: o, symbol: i)] = blocks.count - 1
                    if symbol.binding != ELF.stbLOCAL {
                        definitions[symbol.name] = .tags(blocks.count - 1)
                        definedIn[symbol.name] = o
                    }
                    continue
                }
                guard symbol.binding == ELF.stbGLOBAL || symbol.binding == ELF.stbWEAK,
                      symbol.sectionIndex != ELF.shnUNDEF
                else { continue }
                let value: Resolved
                if symbol.sectionIndex == ELF.shnABS {
                    value = .absolute(symbol.value)
                } else if let s = object.section(of: symbol) {
                    let ref = SectionRef(object: o, section: s)
                    if discarded.contains(ref) { continue }  // another copy is kept
                    value = .quad(ref, offset: symbol.value)
                } else {
                    errors.append(LinkError("\(object.path): \(symbol.name) has the section index "
                                            + "\(symbol.sectionIndex)"))
                    continue
                }
                if let other = definedIn[symbol.name] {
                    if symbol.binding == ELF.stbWEAK { continue }
                    errors.append(duplicate(symbol.name, other, o))
                    continue
                }
                definitions[symbol.name] = value
                definedIn[symbol.name] = o
            }
            for alias in object.aliases { aliases[alias.symbol] = alias.target }
        }

        // Every undefined symbol must resolve.
        var undefined: [String: [String]] = [:]
        for object in collection.objects {
            for symbol in object.file.symbols.dropFirst() where symbol.sectionIndex == ELF.shnUNDEF {
                if !symbol.name.isEmpty, lookup(symbol.name) == nil {
                    undefined[symbol.name, default: []].append(object.module)
                }
            }
        }
        for name in undefined.keys.sorted() {
            errors.append(LinkError("undefined symbol \(name), referred to by "
                                    + undefined[name]!.joined(separator: ", ")))
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
    }

    private func duplicate(_ name: String, _ first: Int, _ second: Int) -> LinkError {
        LinkError("\(name) is defined twice: in \(collection.objects[first].path) "
                  + "and \(collection.objects[second].path)")
    }

    /// A global name, through aliases.
    public func lookup(_ name: String) -> Resolved? {
        var name = name
        var seen: Set<String> = []
        while true {
            if let d = definitions[name] { return d }
            guard let target = aliases[name], seen.insert(name).inserted else { return nil }
            name = target
        }
    }

    /// The symbol `symbol` of object `object`, as a relocation refers to it.
    public func resolve(object: Int, symbol: Int) -> Resolved? {
        let o = collection.objects[object]
        guard symbol > 0, symbol < o.file.symbols.count else { return nil }
        let s = o.file.symbols[symbol]
        if s.type == UFork.sttTags {
            if let b = blockOf[SectionlessSymbol(object: object, symbol: symbol)] { return .tags(b) }
            return lookup(s.name)
        }
        if s.binding == ELF.stbLOCAL {
            if s.sectionIndex == ELF.shnABS { return .absolute(s.value) }
            guard let section = o.section(of: s) else { return nil }
            return .quad(SectionRef(object: object, section: section), offset: s.value)
        }
        return lookup(s.name)
    }

    /// Object format §6 step 4: fixed blocks keep their bases and must not
    /// overlap; the others, in the order of their names, get the lowest
    /// base from 0 at which they overlap no block placed before.
    public mutating func placeTags() throws(LinkErrors) {
        var errors: [LinkError] = []
        var taken: [(base: Int64, end: Int64, name: String)] = []
        for block in blocks where block.fixed {
            let end = block.base + block.size
            if let other = taken.first(where: { block.base < $0.end && $0.base < end }) {
                errors.append(LinkError("the fixed tag blocks \(other.name) and \(block.name) overlap"))
            }
            if block.size > 0 { taken.append((block.base, end, block.name)) }
        }
        guard errors.isEmpty else { throw LinkErrors(errors) }
        let placed = blocks.indices.filter { !blocks[$0].fixed }
            .sorted { (blocks[$0].name, $0) < (blocks[$1].name, $1) }
        for i in placed {
            var base: Int64 = 0
            let size = blocks[i].size
            while let blocking = taken.filter({ base < $0.end && $0.base < base + size }).map(\.end).max() {
                base = blocking
            }
            blocks[i].base = base
            if size > 0 { taken.append((base, base + size, blocks[i].name)) }
        }
    }
}
