import FurcaSema
import FurcaSyntax
import UForkELF

/// Reads the Furca sections of a compiled module.
public enum InterfaceReader {
    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case notAnObject(String)
        case noInterface
        case badHash

        public var description: String {
            switch self {
            case .notAnObject(let why): "not a uFork object: \(why)"
            case .noInterface: "the object has no '.furca.interface' section"
            case .badHash: "the hash of the interface does not match its text"
            }
        }
    }

    /// The interface of an object and the hash that it records.
    public static func interface(of file: ELFFile) throws -> (hash: [UInt8], interface: ObjectInterface) {
        guard let section = file.sections.first(where: { $0.type == UFork.shtInterface }) else {
            throw ReadError.noInterface
        }
        var r = FieldReader(order: file.header.order, bytes: section.data)
        let hash = try r.raw(32)
        let text = try r.str()
        let hidden = try (0..<r.uleb()).map { _ in try r.str() }
        let origins = try (0..<r.uleb()).map { _ in
            ObjectInterface.Origin(start: Int(try r.uleb()), length: Int(try r.uleb()), sourceStart: Int(try r.uleb()))
        }
        let interface = ObjectInterface(text: text, hidden: hidden, origins: origins)
        guard interface.hash(order: file.header.order) == hash else { throw ReadError.badHash }
        return (hash, interface)
    }

    public static func interface(ofObject bytes: [UInt8]) throws -> (hash: [UInt8], interface: ObjectInterface) {
        let file: ELFFile
        do { file = try ELFFile(bytes: bytes) } catch { throw ReadError.notAnObject("\(error)") }
        guard WordFormat(header: file.header) != nil, file.header.type == ELF.etREL else {
            throw ReadError.notAnObject("the header is not that of a uFork object")
        }
        return try interface(of: file)
    }

    /// Parses the text of an interface, where bodies may be omitted, as the
    /// module `name` for semantic analysis. Hidden names stay out of reach
    /// of importers because the interface does not export them.
    public static func importedModule(name: String, interface: ObjectInterface, nodeIDBase: UInt32,
                                      diagnostics: inout DiagnosticEngine) -> ImportedModule {
        let file = SourceFile(name: "\(name) (interface)", text: interface.text)
        let module = Parser.parse(file, nodeIDBase: nodeIDBase, bodiesOptional: true, diagnostics: &diagnostics)
        return ImportedModule(name: name, module: module, file: file)
    }
}
