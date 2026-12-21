import Crypto
import UForkELF

/// An object read for linking: its ELF contents and the Furca sections of
/// object format §5.5 to §5.7.
public struct LinkObject: Sendable {
    /// `NT_FURCA_MODULE` (object format §5.5).
    public struct ModuleNote: Equatable, Sendable {
        public var profile: UInt8
        public var name: String
        public var language: String
        public var producer: String
        public var source: [UInt8]
    }

    /// An entry of `.furca.imports` (object format §5.6).
    public struct Import: Equatable, Sendable {
        public var name: String
        public var isSrc: Bool
        /// All zeros for a module that is not a Furca module.
        public var interfaceHash: [UInt8]
    }

    public struct TypedName: Equatable, Sendable {
        public var symbol: String
        public var type: String
    }

    public struct Alias: Equatable, Sendable {
        public var symbol: String
        public var target: String
    }

    /// A COMDAT group: its signature and its member sections.
    public struct Group: Equatable, Sendable {
        public var section: Int
        public var signature: String
        public var flags: UInt32
        public var members: [Int]
    }

    /// Where the object was read from, for messages.
    public var path: String
    public var file: ELFFile
    public var format: WordFormat
    public var note: ModuleNote
    public var imports: [Import]
    public var typedNames: [TypedName]
    public var aliases: [Alias]
    /// The hash of `.furca.interface`.
    public var interfaceHash: [UInt8]
    /// The relocations of each section, by the index of the section they apply to.
    public var relocations: [Int: [ELFFile.Relocation]]
    public var groups: [Group]

    public var module: String { note.name }

    public init(path: String, bytes: [UInt8]) throws(LinkError) {
        func bad(_ why: String) -> LinkError { LinkError("\(path): \(why)") }
        let file: ELFFile
        do { file = try ELFFile(bytes: bytes) } catch { throw bad("not an ELF file: \(error)") }
        guard let format = WordFormat(header: file.header) else {
            throw bad("not a uFork object: machine, class, byte order or flags unknown")
        }
        guard file.header.type == ELF.etREL else { throw bad("not a relocatable object") }
        self.path = path
        self.file = file
        self.format = format

        do {
            // The module note.
            guard let noteSection = file.section(named: ".note.furca"),
                  let note = try file.notes(noteSection).first(where: {
                      $0.owner == UFork.noteOwner && $0.type == UFork.ntModule
                  })
            else { throw bad("no module note NT_FURCA_MODULE") }
            var r = FieldReader(order: file.header.order, bytes: note.descriptor)
            self.note = ModuleNote(profile: try r.u8(), name: try r.str(), language: try r.str(),
                                   producer: try r.str(), source: try r.raw(32))

            // The imports.
            guard let importsSection = file.sections.first(where: { $0.type == UFork.shtImports }) else {
                throw bad("no '.furca.imports' section")
            }
            r = FieldReader(order: file.header.order, bytes: importsSection.data)
            imports = try (0..<r.uleb()).map { _ in
                Import(name: try r.str(), isSrc: try r.u8() != 0, interfaceHash: try r.raw(32))
            }
            typedNames = try (0..<r.uleb()).map { _ in TypedName(symbol: try r.str(), type: try r.str()) }
            aliases = try (0..<r.uleb()).map { _ in Alias(symbol: try r.str(), target: try r.str()) }

            // The interface: its hash, which must be the digest of the rest.
            guard let interface = file.sections.first(where: { $0.type == UFork.shtInterface }),
                  interface.data.count >= 32
            else { throw bad("no '.furca.interface' section") }
            interfaceHash = Array(interface.data[0..<32])
            guard Array(SHA256.hash(data: interface.data[32...])) == interfaceHash else {
                throw bad("the hash of '.furca.interface' does not match its contents")
            }

            // Relocations and groups.
            var relocations: [Int: [ELFFile.Relocation]] = [:]
            var groups: [Group] = []
            for (index, section) in file.sections.enumerated() {
                switch section.type {
                case ELF.shtRELA:
                    relocations[Int(section.info), default: []] += try file.relocations(of: section)
                case ELF.shtGROUP:
                    let (flags, members) = try file.group(section)
                    let symbol = Int(section.info)
                    guard symbol < file.symbols.count else { throw bad("group \(index) has no signature") }
                    groups.append(Group(section: index, signature: file.symbols[symbol].name, flags: flags,
                                        members: members))
                default:
                    break
                }
            }
            self.relocations = relocations
            self.groups = groups
        } catch let error as LinkError {
            throw error
        } catch {
            throw bad("malformed: \(error)")
        }
    }

    /// The section that a symbol of this object is defined in, if any.
    public func section(of symbol: ELFFile.Symbol) -> Int? {
        let index = Int(symbol.sectionIndex)
        guard symbol.sectionIndex != ELF.shnUNDEF, symbol.sectionIndex < ELF.shnLORESERVE,
              index < file.sections.count
        else { return nil }
        return index
    }

    /// The sections of quads: allocated `SHT_PROGBITS`.
    public func isQuadSection(_ index: Int) -> Bool {
        let s = file.sections[index]
        return s.type == ELF.shtPROGBITS && s.flags & ELF.shfALLOC != 0
    }
}
