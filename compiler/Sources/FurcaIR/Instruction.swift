import FurcaSyntax

public enum DictOp: String, Hashable, Sendable { case has, get, add, set, del }
public enum AluOp: String, Hashable, Sendable { case not, and, or, xor, add, sub, mul, div, lsl, lsr, asr, rol, ror }
public enum CmpOp: String, Hashable, Sendable { case eq, ge, gt, lt, le, ne }
public enum ActorOp: String, Hashable, Sendable { case send, post, create, become, `self` }
public enum EndOp: String, Hashable, Sendable { case abort, stop, commit }

/// An instruction of uFork IR with its immediate value.
public enum IROp: Hashable, Sendable {
    case typeq(IRValue)
    case quad(Int)
    case dict(DictOp)
    case pair(Int)
    case part(Int)
    case nth(Int)
    case push(IRValue)
    case drop(Int)
    case pick(Int)
    case dup(Int)
    case roll(Int)
    case alu(AluOp)
    case eq(IRValue)
    case cmp(CmpOp)
    case msg(Int)
    case state(Int)
    case actor(ActorOp)
    case assert(IRValue)
    case `if`
    case jump
    case end(EndOp)

    /// The name of the operation in IR JSON.
    public var name: String {
        switch self {
        case .typeq: "typeq"
        case .quad: "quad"
        case .dict: "dict"
        case .pair: "pair"
        case .part: "part"
        case .nth: "nth"
        case .push: "push"
        case .drop: "drop"
        case .pick: "pick"
        case .dup: "dup"
        case .roll: "roll"
        case .alu: "alu"
        case .eq: "eq"
        case .cmp: "cmp"
        case .msg: "msg"
        case .state: "state"
        case .actor: "actor"
        case .assert: "assert"
        case .if: "if"
        case .jump: "jump"
        case .end: "end"
        }
    }

    /// Whether the instruction continues with `k`; `if` continues with
    /// `t` and `f`, `jump` and `end` with neither.
    public var hasContinuation: Bool {
        switch self {
        case .if, .jump, .end: false
        default: true
        }
    }

    /// How many items the instruction leaves on the stack minus how many
    /// it takes (uFork `docs/vm.md`).
    public var stackEffect: Int {
        switch self {
        case .typeq, .nth, .roll, .eq: 0
        case .quad(let n): n >= 0 ? 1 - n : -n - 1
        case .dict(let op): [.add, .set].contains(op) ? -2 : -1
        case .pair(let n): -n
        case .part(let n): n
        case .push, .pick, .msg, .state: 1
        case .drop(let n): -n
        case .dup(let n): n
        // `div` leaves the remainder and the quotient (`n d -> r q`).
        case .alu(let op): op == .not || op == .div ? 0 : -1
        case .cmp: -1
        case .actor(let op):
            switch op {
            case .send, .become: -2
            case .post: -3
            case .create: -1
            case .self: 1
            }
        case .assert, .if, .jump: -1
        case .end: 0
        }
    }
}

/// Where an instruction continues: another instruction of the module, or
/// a value that is code, such as a ref to an imported instruction.
public enum IRLink: Hashable, Sendable {
    case instr(InstrID)
    case value(IRValue)
}

public struct Instruction: Hashable, Sendable {
    public var op: IROp
    /// The continuation; for `if`, the branch taken on `true`.
    public var k: IRLink?
    /// For `if`, the branch taken on `false`.
    public var f: IRLink?
    /// The source of the expression or statement that produced it.
    public var debug: SourceRange?
    /// The depth of the stack before the instruction, counted from the
    /// start of its code.
    public var depth: Int

    public init(op: IROp, k: IRLink? = nil, f: IRLink? = nil, debug: SourceRange? = nil, depth: Int) {
        self.op = op
        self.k = k
        self.f = f
        self.debug = debug
        self.depth = depth
    }
}
