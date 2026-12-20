import FurcaSyntax

/// Writes an IR module as uFork IR JSON (`docs/ir.md`), byte for byte the
/// same for the same module: keys in a fixed order, `kind` first, and
/// nothing that depends on the iteration order of dictionaries.
///
/// uFork IR has no tag blocks and no program-wide atoms, so the writer
/// places the tags for the module alone, from 0 upward unless `at` fixes a
/// block, and writes atoms and the symbol type as private definitions; the
/// top-level `"furca"` property says so. Instructions that more than one
/// place reaches, such as loop heads, return points and abort sites,
/// become private definitions named `#i<n>`; the others are written
/// inline where they continue.
public struct IRJSONWriter {
    public struct Options: Sendable {
        /// Writes a `debug` object on every instruction and definition.
        public var debug: Bool
        public var compilerVersion: String

        public init(debug: Bool = true, compilerVersion: String = "0.1.0") {
            self.debug = debug
            self.compilerVersion = compilerVersion
        }
    }

    let module: IRModule
    let file: SourceFile?
    let options: Options
    /// The base of each tag block.
    private var bases: [String: Int] = [:]
    /// Instructions written as definitions of their own, by index.
    private var named: Set<Int> = []
    /// Instructions that are the value of a definition, and its name.
    private var definitionOf: [Int: String] = [:]
    private var atoms: [String] = []
    private var usesSymbolType = false

    public init(module: IRModule, file: SourceFile? = nil, options: Options = Options()) {
        self.module = module
        self.file = file
        self.options = options
        placeTags()
        analyze()
    }

    /// The JSON text, ending in a newline.
    public func write() -> String {
        var out = JSONOutput()
        out.object { o in
            o.key("lang") { $0.string("uFork") }
            o.key("ast") { writeModule(&$0) }
            o.key("furca") { f in
                f.object { o in
                    o.key("version") { $0.string(options.compilerVersion) }
                    o.key("tags") { $0.string("placed for this module alone, from 0 upward unless 'at' fixes a block") }
                    o.key("atoms") { $0.string("private definitions; the linker makes one per name for a program") }
                    o.key("blocks") { b in
                        b.object { o in
                            for block in module.tagBlocks {
                                o.key(block.name) { $0.number(Int64(bases[block.name] ?? 0)) }
                            }
                        }
                    }
                }
            }
        }
        return out.text + "\n"
    }

    // MARK: Analysis

    private mutating func placeTags() {
        var used: [ClosedRange<Int>] = module.tagBlocks.compactMap { block in
            block.fixedBase.map { $0...($0 + max(block.members.count, 1) - 1) }
        }
        var next = 0
        for block in module.tagBlocks {
            if let fixed = block.fixedBase {
                bases[block.name] = fixed
                continue
            }
            let size = max(block.members.count, 1)
            while let clash = used.first(where: { $0.overlaps(next...(next + size - 1)) }) {
                next = clash.upperBound + 1
            }
            bases[block.name] = next
            used.append(next...(next + size - 1))
            next += size
        }
    }

    private mutating func analyze() {
        var incoming = [Int](repeating: 0, count: module.instructions.count)
        func value(_ v: IRValue) {
            switch v {
            case .instr(let id), .site(let id):
                named.insert(id.index)
            case .pair(let a, let b):
                value(a)
                value(b)
            case .dict(let k, let x, let n):
                value(k)
                value(x)
                value(n)
            case .quad(let t, let fields):
                value(t)
                fields.forEach(value)
            case .atom(let name):
                if !atoms.contains(name) { atoms.append(name) }
                usesSymbolType = true
            case .symbolType:
                usesSymbolType = true
            default:
                break
            }
        }
        for definition in module.definitions {
            if case .instr(let id) = definition.value, definitionOf[id.index] == nil {
                definitionOf[id.index] = definition.name
                incoming[id.index] += 1
            } else {
                value(definition.value)
            }
        }
        for instr in module.instructions {
            for link in [instr.k, instr.f] {
                switch link {
                case .instr(let id)?: incoming[id.index] += 1
                case .value(let v)?: value(v)
                case nil: break
                }
            }
            switch instr.op {
            case .typeq(let v), .push(let v), .eq(let v), .assert(let v): value(v)
            default: break
            }
        }
        for (index, count) in incoming.enumerated() where count > 1 { named.insert(index) }
        // A definition's own entry that is also reached otherwise keeps the
        // definition's name.
        for index in named where definitionOf[index] != nil { named.remove(index) }
        atoms.sort()
    }

    private func name(of index: Int) -> String {
        definitionOf[index] ?? "#i\(index)"
    }

    // MARK: Writing

    private func writeModule(_ out: inout JSONOutput) {
        out.object { o in
            o.key("kind") { $0.string("module") }
            o.key("import") { i in
                i.object { o in
                    for (name, src) in module.imports { o.key(name) { $0.string(src) } }
                }
            }
            o.key("define") { d in
                d.object { o in
                    for definition in module.definitions {
                        o.key(definition.name) { out in
                            if case .instr(let id) = definition.value, definitionOf[id.index] == definition.name {
                                writeInstr(id.index, &out)
                            } else {
                                writeValue(definition.value, &out)
                            }
                        }
                    }
                    for index in named.sorted() {
                        o.key(name(of: index)) { writeInstr(index, &$0) }
                    }
                    if usesSymbolType {
                        o.key("#:symbol_t") { t in
                            t.object { o in
                                o.key("kind") { $0.string("type") }
                                o.key("arity") { $0.number(1) }
                            }
                        }
                    }
                    for atom in atoms {
                        o.key("#\(atom)") { a in
                            a.object { o in
                                o.key("kind") { $0.string("quad") }
                                o.key("t") { writeRef(nil, "#:symbol_t", &$0) }
                                o.key("x") { writeValue(.string(Array(atom.unicodeScalars)), &$0) }
                            }
                        }
                    }
                }
            }
            o.key("export") { e in
                e.array { a in
                    for name in module.exports { a.element { $0.string(name) } }
                }
            }
        }
    }

    /// Writes the instruction at `index` in place, or a ref to it when it
    /// is a definition and `inline` is false.
    private func writeLink(_ link: IRLink?, _ out: inout JSONOutput) {
        switch link {
        case .instr(let id)?:
            if named.contains(id.index) || definitionOf[id.index] != nil {
                writeRef(nil, name(of: id.index), &out)
            } else {
                writeInstr(id.index, &out)
            }
        case .value(let value)?:
            writeValue(value, &out)
        case nil:
            writeValue(.undef, &out)
        }
    }

    private func writeInstr(_ index: Int, _ out: inout JSONOutput) {
        let instr = module.instructions[index]
        out.object { o in
            o.key("kind") { $0.string("instr") }
            o.key("op") { $0.string(instr.op.name) }
            switch instr.op {
            case .if:
                o.key("t") { writeLink(instr.k, &$0) }
                o.key("f") { writeLink(instr.f, &$0) }
            case .jump:
                break
            case .end(let op):
                o.key("imm") { $0.string(op.rawValue) }
            default:
                o.key("imm") { writeImmediate(instr.op, &$0) }
                o.key("k") { writeLink(instr.k, &$0) }
            }
            if options.debug, let range = instr.debug {
                o.key("debug") { writeDebug(range, &$0) }
            }
        }
    }

    private func writeImmediate(_ op: IROp, _ out: inout JSONOutput) {
        switch op {
        case .typeq(let v), .push(let v), .eq(let v), .assert(let v): writeValue(v, &out)
        case .quad(let n), .pair(let n), .part(let n), .nth(let n), .drop(let n), .pick(let n), .dup(let n),
             .roll(let n), .msg(let n), .state(let n):
            out.number(Int64(n))
        case .dict(let o): out.string(o.rawValue)
        case .alu(let o): out.string(o.rawValue)
        case .cmp(let o): out.string(o.rawValue)
        case .actor(let o): out.string(o.rawValue)
        case .end(let o): out.string(o.rawValue)
        case .if, .jump: out.null()
        }
    }

    private func writeDebug(_ range: SourceRange, _ out: inout JSONOutput) {
        out.object { o in
            o.key("kind") { $0.string("debug") }
            o.key("src") { $0.string(module.source) }
            o.key("start") { $0.number(Int64(range.start)) }
            o.key("end") { $0.number(Int64(range.end)) }
        }
    }

    private func writeRef(_ moduleName: String?, _ name: String, _ out: inout JSONOutput) {
        out.object { o in
            o.key("kind") { $0.string("ref") }
            if let moduleName { o.key("module") { $0.string(moduleName) } }
            o.key("name") { $0.string(name) }
        }
    }

    func writeValue(_ value: IRValue, _ out: inout JSONOutput) {
        switch value {
        case .literal(let literal):
            out.object { o in
                o.key("kind") { $0.string("literal") }
                o.key("value") { $0.string(literal.rawValue) }
            }
        case .fixnum(let n):
            out.number(n)
        case .type(let type):
            out.object { o in
                o.key("kind") { $0.string("type") }
                if let name = type.name {
                    o.key("name") { $0.string(name) }
                } else if case .custom(let arity) = type {
                    o.key("arity") { $0.number(Int64(arity)) }
                }
            }
        case .pair(let head, let tail):
            out.object { o in
                o.key("kind") { $0.string("pair") }
                o.key("head") { writeValue(head, &$0) }
                o.key("tail") { writeValue(tail, &$0) }
            }
        case .dict(let key, let v, let next):
            out.object { o in
                o.key("kind") { $0.string("dict") }
                o.key("key") { writeValue(key, &$0) }
                o.key("value") { writeValue(v, &$0) }
                o.key("next") { writeValue(next, &$0) }
            }
        case .quad(let t, let fields):
            out.object { o in
                o.key("kind") { $0.string("quad") }
                o.key("t") { writeValue(t, &$0) }
                for (key, field) in zip(["x", "y", "z"], fields) { o.key(key) { writeValue(field, &$0) } }
            }
        case .ref(let ref):
            writeRef(ref.module, ref.name, &out)
        case .instr(let id), .site(let id):
            writeRef(nil, name(of: id.index), &out)
        case .tag(let tag):
            out.number(Int64((bases[tag.block] ?? 0) + tag.position))
        case .atom(let name):
            writeRef(nil, "#\(name)", &out)
        case .symbolType:
            writeRef(nil, "#:symbol_t", &out)
        }
    }
}

/// A minimal JSON printer with two-space indentation.
struct JSONOutput {
    private(set) var text = ""
    private var indent = 0

    mutating func string(_ s: String) {
        text += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": text += "\\\""
            case "\\": text += "\\\\"
            case "\n": text += "\\n"
            case "\r": text += "\\r"
            case "\t": text += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                text += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: text.unicodeScalars.append(scalar)
            }
        }
        text += "\""
    }

    mutating func number(_ n: Int64) { text += String(n) }
    mutating func null() { text += "null" }

    struct Object {
        fileprivate var output: JSONOutput
        fileprivate var count = 0

        mutating func key(_ key: String, _ body: (inout JSONOutput) -> Void) {
            output.text += count == 0 ? "\n" : ",\n"
            output.text += String(repeating: "  ", count: output.indent)
            output.string(key)
            output.text += ": "
            body(&output)
            count += 1
        }
    }

    struct Array {
        fileprivate var output: JSONOutput
        fileprivate var count = 0

        mutating func element(_ body: (inout JSONOutput) -> Void) {
            output.text += count == 0 ? "" : ", "
            body(&output)
            count += 1
        }
    }

    mutating func object(_ body: (inout Object) -> Void) {
        text += "{"
        indent += 1
        var o = Object(output: self)
        body(&o)
        self = o.output
        indent -= 1
        if o.count > 0 { text += "\n" + String(repeating: "  ", count: indent) }
        text += "}"
    }

    mutating func array(_ body: (inout Array) -> Void) {
        text += "["
        var a = Array(output: self)
        body(&a)
        self = a.output
        text += "]"
    }
}
