import UForkELF

extension WordFormat {
    /// The name of the format in messages.
    var name: String { "\(bits)-bit words" }
}

/// The objects of a program (object format §6 steps 1 and 2), in layout
/// order: depth-first post-order of the imports from the root module, in
/// the order of `.furca.imports`.
public struct CollectedObjects: Sendable {
    public var objects: [LinkObject]
    /// The index in `objects` of each module.
    public var index: [String: Int]

    public var root: LinkObject { objects[objects.count - 1] }

    /// Collects the objects from `root`, reading `a/b/c.o` for the module
    /// `a.b.c` from the first of the `search` directories that has it.
    /// `read` gives the bytes of a file, or nil if there is none.
    public static func collect(root: String, search: [String], format: WordFormat,
                               read: (String) -> [UInt8]?) throws(LinkErrors) -> CollectedObjects {
        let collector = withoutActuallyEscaping(read) { read in
            var collector = Collector(search: search, format: format, read: read)
            collector.visit(root, importedBy: nil)
            if collector.errors.isEmpty { collector.checkInterfaces() }
            return (objects: collector.objects, index: collector.index, errors: collector.errors)
        }
        guard collector.errors.isEmpty else { throw LinkErrors(collector.errors) }
        return CollectedObjects(objects: collector.objects, index: collector.index)
    }

    /// The path of the object of `module` relative to a search directory.
    public static func relativePath(of module: String) -> String {
        module.split(separator: ".").joined(separator: "/") + ".o"
    }
}

private struct Collector {
    let search: [String]
    let format: WordFormat
    let read: (String) -> [UInt8]?
    var objects: [LinkObject] = []
    var index: [String: Int] = [:]
    var errors: [LinkError] = []
    /// The modules being visited, from the root.
    var path: [String] = []
    /// The modules that could not be read, reported once.
    var failed: Set<String> = []

    mutating func visit(_ module: String, importedBy importer: String?) {
        if index[module] != nil || failed.contains(module) { return }
        if let start = path.firstIndex(of: module) {
            let cycle = path[start...] + [module]
            errors.append(LinkError("import cycle: " + cycle.joined(separator: " -> ")))
            return
        }
        guard let object = load(module, importedBy: importer) else {
            failed.insert(module)
            return
        }
        path.append(module)
        for imported in object.imports {
            if imported.isSrc {
                errors.append(LinkError("no object for '\(imported.name)', imported by \(module): "
                                        + "modules imported by src string are not linked"))
                continue
            }
            visit(imported.name, importedBy: module)
        }
        path.removeLast()
        index[module] = objects.count
        objects.append(object)
    }

    mutating func load(_ module: String, importedBy importer: String?) -> LinkObject? {
        let relative = CollectedObjects.relativePath(of: module)
        let by = importer.map { ", imported by \($0)," } ?? ""
        for directory in search {
            let file = directory.hasSuffix("/") ? directory + relative : directory + "/" + relative
            guard let bytes = read(file) else { continue }
            do {
                let object = try LinkObject(path: file, bytes: bytes)
                guard object.format == format else {
                    errors.append(LinkError("\(file): compiled for \(object.format.name), "
                                            + "but the target needs \(format.name)"))
                    return nil
                }
                guard object.module == module else {
                    errors.append(LinkError("\(file): holds the module \(object.module), not \(module)"))
                    return nil
                }
                return object
            } catch {
                errors.append(error)
                return nil
            }
        }
        errors.append(LinkError("no object for the module \(module)\(by) in the search directories"))
        return nil
    }

    /// Object format §6 step 2: each importer was compiled against the
    /// interface that the imported object has.
    mutating func checkInterfaces() {
        let zero = [UInt8](repeating: 0, count: 32)
        for importer in objects {
            for imported in importer.imports {
                guard let i = index[imported.name] else { continue }
                let object = objects[i]
                guard object.note.language == "furca", imported.interfaceHash != zero else { continue }
                if imported.interfaceHash != object.interfaceHash {
                    errors.append(LinkError("\(importer.module) is out of date with respect to \(object.module): "
                                            + "recompile it"))
                }
            }
        }
    }
}
