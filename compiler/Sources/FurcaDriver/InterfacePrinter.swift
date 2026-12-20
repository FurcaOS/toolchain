import FurcaSyntax

/// Prints the interface of a module (object format §5.7): its imports and
/// exported declarations with complete signatures, the bodies of mixins and
/// of default protocol members verbatim, and the signatures of the private
/// declarations that those bodies use, which it lists as hidden.
public struct InterfacePrinter {
    let module: Module
    let canonical: CanonicalText

    public init(module: Module, file: SourceFile) {
        self.module = module
        self.canonical = CanonicalText(file: file)
    }

    public static func interface(of module: Module, file: SourceFile) -> ObjectInterface {
        InterfacePrinter(module: module, file: file).interface()
    }

    func name(of decl: Decl) -> String? {
        switch decl.kind {
        case .const(let d): d.name.name
        case .typeAlias(let d): d.name.name
        case .fn(let d): d.name.name
        case .record(let d): d.name.name
        case .enum(let d): d.name.name
        case .protocol(let d): d.name.name
        case .projection(let d): d.name.name
        case .mixin(let d): d.name.name
        case .actor(let d): d.name.name
        case .boot, .test: nil
        }
    }

    /// The ranges that the interface leaves out of a declaration: the bodies
    /// of functions, methods and handlers, and the fields of actors.
    func omitted(in decl: Decl) -> [Range<Int>] {
        var result: [Range<Int>] = []
        func body(_ fn: FnDecl) {
            switch fn.body {
            case .block(let block)?:
                result.append(block.range.start..<block.range.end)
            case .expr(let e)?:
                let start = canonical.start(ofTokenBefore: e.range.start, if: .op(.assign)) ?? e.range.start
                result.append(start..<e.range.end)
            case nil:
                break
            }
        }
        switch decl.kind {
        case .fn(let fn):
            body(fn)
        case .record(let r):
            r.methods.forEach(body)
        case .enum(let e):
            e.methods.forEach(body)
        case .actor(let a):
            for member in a.body.members {
                switch member {
                case .field(let f): result.append(f.range.start..<f.range.end)
                case .method(let m): body(m)
                case .handler(let h):
                    if let block = h.body { result.append(block.range.start..<block.range.end) }
                }
            }
        default:
            break
        }
        return result
    }

    /// Whether the interface keeps a declaration's bodies verbatim.
    func keepsBodies(_ decl: Decl) -> Bool {
        switch decl.kind {
        case .mixin: true
        case .protocol(let p):
            p.members.contains { member in
                switch member {
                case .handler(let h): h.body != nil
                case .method(let m): m.body != nil
                case .event: false
                }
            }
        default: false
        }
    }

    public func interface() -> ObjectInterface {
        let exported = module.items.filter { $0.isExported && name(of: $0.decl) != nil }
        guard !exported.isEmpty else { return ObjectInterface() }

        // The private declarations that verbatim bodies use.
        let exportedNames = Set(exported.compactMap { name(of: $0.decl) })
        let privates = module.items.filter { !$0.isExported && name(of: $0.decl) != nil }
        var hidden: [String] = []
        for item in exported where keepsBodies(item.decl) {
            let used = Set(canonical.tokens.filter {
                $0.range.lowerBound >= item.decl.range.start && $0.range.lowerBound < item.decl.range.end
            }.map { canonical.file.text($0.range) })
            for p in privates {
                if let n = name(of: p.decl), used.contains(n), !exportedNames.contains(n), !hidden.contains(n) {
                    hidden.append(n)
                }
            }
        }

        var text = ""
        var length = 0
        var origins: [ObjectInterface.Origin] = []
        func append(_ line: String) {
            text += line + "\n"
            length += line.unicodeScalars.count + 1
        }
        for decl in module.imports {
            append(canonical.print(decl.range))
        }
        for item in module.items {
            guard let n = name(of: item.decl), item.isExported || hidden.contains(n) else { continue }
            let printed = canonical.print(item.decl.range, omitting: omitted(in: item.decl))
            let prefix = item.isExported ? "export " : ""
            if keepsBodies(item.decl) {
                // The declaration's text maps to the source from its first token.
                origins.append(ObjectInterface.Origin(start: length + prefix.unicodeScalars.count,
                                                      length: printed.unicodeScalars.count,
                                                      sourceStart: item.decl.range.start))
            }
            append(prefix + printed)
        }
        return ObjectInterface(text: text, hidden: hidden, origins: origins)
    }
}
