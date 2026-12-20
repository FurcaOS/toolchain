/// A readable listing of an IR module, for tests and `--emit-ir-dump`.
public enum IRDumper {
    public static func dump(_ module: IRModule) -> String {
        var lines: [String] = []
        for (name, src) in module.imports { lines.append("import \(name) = \"\(src)\"") }
        for block in module.tagBlocks {
            let base = block.fixedBase.map { " at \($0)" } ?? ""
            lines.append("tags \(block.name)\(base): \(block.members.joined(separator: ", "))")
        }
        for definition in module.definitions {
            let exported = module.exports.contains(definition.name) ? "export " : ""
            lines.append("\(exported)define \(definition.name) = \(describe(definition.value))")
        }
        for (index, instr) in module.instructions.enumerated() {
            lines.append(describe(InstrID(index), instr))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func describe(_ id: InstrID, _ instr: Instruction) -> String {
        var line = "\(id) [\(instr.depth)] \(instr.op.name)"
        if let imm = immediate(instr.op) { line += " \(imm)" }
        switch instr.op {
        case .if:
            line += " → \(describe(instr.k)), \(describe(instr.f))"
        case .jump, .end:
            break
        default:
            line += " → \(describe(instr.k))"
        }
        return line
    }

    static func describe(_ link: IRLink?) -> String {
        switch link {
        case .instr(let id): id.description
        case .value(let value): describe(value)
        case nil: "?"
        }
    }

    static func immediate(_ op: IROp) -> String? {
        switch op {
        case .typeq(let v), .push(let v), .eq(let v), .assert(let v): describe(v)
        case .quad(let n), .pair(let n), .part(let n), .nth(let n), .drop(let n), .pick(let n), .dup(let n),
             .roll(let n), .msg(let n), .state(let n): "\(n)"
        case .dict(let op): op.rawValue
        case .alu(let op): op.rawValue
        case .cmp(let op): op.rawValue
        case .actor(let op): op.rawValue
        case .end(let op): op.rawValue
        case .if, .jump: nil
        }
    }

    public static func describe(_ value: IRValue) -> String {
        switch value {
        case .literal(let literal):
            switch literal {
            case .undef: return "#?"
            case .nil: return "#nil"
            case .true: return "#t"
            case .false: return "#f"
            }
        case .fixnum(let n): return "\(n)"
        case .type(let type): return type.name.map { "#\($0)_t" } ?? "type/\(arityOf(type))"
        case .pair:
            var elements: [String] = []
            var rest = value
            while case .pair(let head, let tail) = rest {
                elements.append(describe(head))
                rest = tail
            }
            if rest == .nil { return "[" + elements.joined(separator: ", ") + "]" }
            return "(" + elements.joined(separator: ", ") + ", " + describe(rest) + ")"
        case .dict:
            var entries: [String] = []
            var rest = value
            while case .dict(let key, let v, let next) = rest {
                entries.append("\(describe(key)): \(describe(v))")
                rest = next
            }
            return "{" + entries.joined(separator: ", ") + "}"
        case .quad(let t, let fields):
            return "quad(" + ([describe(t)] + fields.map(describe)).joined(separator: ", ") + ")"
        case .ref(let ref): return ref.module.map { "\($0).\(ref.name)" } ?? ref.name
        case .instr(let id): return "@\(id)"
        case .tag(let tag): return "tag(\(tag.module.map { "\($0)." } ?? "")\(tag.block)+\(tag.position))"
        case .atom(let name): return "atom(\(name))"
        case .site(let id): return "site(\(id))"
        case .symbolType: return "#symbol_t"
        }
    }

    private static func arityOf(_ type: IRType) -> Int {
        if case .custom(let arity) = type { return arity }
        return 0
    }
}
