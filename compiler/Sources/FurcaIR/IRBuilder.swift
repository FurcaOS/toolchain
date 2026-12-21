import FurcaSyntax

/// An open continuation: the `k` or the `f` of an instruction that does
/// not yet name where it goes, or a `push` of a return address that does
/// not yet name its code.
public struct Hole: Hashable, Sendable {
    public enum Slot: Hashable, Sendable { case k, f, address }
    public let instr: InstrID
    public let slot: Slot
}

/// The state of the code being built at one point: the continuations
/// that the next instruction fills, and the depth of the stack there.
/// A flow without holes is unreachable.
public struct Flow: Hashable, Sendable {
    public var holes: [Hole]
    public var depth: Int

    public static let unreachable = Flow(holes: [], depth: 0)
    public var isReachable: Bool { !holes.isEmpty }
}

/// Builds the instruction graphs of a module. Each emitted instruction
/// becomes the continuation of the open holes, so straight-line code
/// links itself; `emitIf` splits the flow, `merge` joins flows again and
/// `link(to:)` closes them with a back edge. The builder tracks the depth
/// of the stack at every instruction, which the lowering needs to find
/// locals with `pick` and `roll`.
public struct IRBuilder {
    public var module: IRModule
    public private(set) var flow: Flow = .unreachable
    /// Whether code was begun and nothing was emitted yet: the next
    /// instruction is the entry of the code.
    private var atEntry = false
    /// The source range that new instructions record.
    public var debug: SourceRange?

    public init(module: IRModule) {
        self.module = module
    }

    public var depth: Int { flow.depth }
    public var isReachable: Bool { flow.isReachable || atEntry }

    /// Starts a new piece of code with `depth` items on the stack; the
    /// next instruction emitted is its entry.
    public mutating func begin(depth: Int = 0) {
        flow = Flow(holes: [], depth: depth)
        atEntry = true
    }

    /// Starts the code to which a call returns: the `push` instructions in
    /// `returnAddresses` get the address of its first instruction. They are
    /// holes of the flow, so the code may begin where flows join.
    public mutating func beginReturn(depth: Int, returnAddresses: [InstrID]) {
        flow = Flow(holes: returnAddresses.map { Hole(instr: $0, slot: .address) }, depth: depth)
        atEntry = false
    }

    /// Emits `op` as the continuation of the open holes.
    @discardableResult
    public mutating func emit(_ op: IROp, debug range: SourceRange? = nil) -> InstrID {
        precondition(isReachable, "emitting \(op.name) in unreachable code")
        let id = InstrID(module.instructions.count)
        module.instructions.append(Instruction(op: op, debug: range ?? debug, depth: flow.depth))
        fill(flow.holes, with: .instr(id))
        atEntry = false
        let depth = flow.depth + op.stackEffect
        precondition(depth >= 0, "\(op.name) at depth \(flow.depth) underflows the stack")
        switch op {
        case .if, .jump, .end:
            flow = Flow(holes: [], depth: depth)
        default:
            flow = Flow(holes: [Hole(instr: id, slot: .k)], depth: depth)
        }
        return id
    }

    /// Emits `if` and returns the flows of its two branches. The builder
    /// is left unreachable; `resume` one of the flows to continue.
    public mutating func emitIf(debug range: SourceRange? = nil) -> (then: Flow, else: Flow) {
        let id = emit(.if, debug: range)
        return (Flow(holes: [Hole(instr: id, slot: .k)], depth: flow.depth),
                Flow(holes: [Hole(instr: id, slot: .f)], depth: flow.depth))
    }

    /// Everything that says where the next instruction goes, to lower
    /// other code in between and come back.
    public struct State {
        fileprivate let flow: Flow
        fileprivate let atEntry: Bool
    }

    public var state: State { State(flow: flow, atEntry: atEntry) }

    public mutating func restore(_ state: State) {
        flow = state.flow
        atEntry = state.atEntry
    }

    /// Continues building at `flow`.
    public mutating func resume(_ flow: Flow) {
        self.flow = flow
        atEntry = false
    }

    /// Joins flows: the next instruction continues all of them. Their
    /// stacks must have the same depth.
    public mutating func merge(_ flows: [Flow]) {
        let reachable = flows.filter(\.isReachable)
        guard let first = reachable.first else {
            flow = .unreachable
            atEntry = false
            return
        }
        for other in reachable.dropFirst() {
            precondition(other.depth == first.depth, "merging stacks of depths \(first.depth) and \(other.depth)")
        }
        flow = Flow(holes: reachable.flatMap(\.holes), depth: first.depth)
        atEntry = false
    }

    /// Closes the current flow by continuing at an instruction emitted
    /// before, such as the head of a loop.
    public mutating func link(to target: InstrID) {
        guard flow.isReachable else { return }
        precondition(module[target].depth == flow.depth,
                     "linking depth \(flow.depth) to \(target) at depth \(module[target].depth)")
        fill(flow.holes, with: .instr(target))
        flow = .unreachable
    }

    /// Closes the current flow by continuing in code outside this
    /// module's arena, such as an imported definition.
    public mutating func link(to value: IRValue) {
        fill(flow.holes, with: .value(value))
        flow = .unreachable
    }

    private mutating func fill(_ holes: [Hole], with link: IRLink) {
        for hole in holes {
            switch hole.slot {
            case .k: module[hole.instr].k = link
            case .f: module[hole.instr].f = link
            case .address:
                switch link {
                case .instr(let id): module[hole.instr].op = .push(.instr(id))
                case .value(let value): module[hole.instr].op = .push(value)
                }
            }
        }
    }

    // MARK: Definitions

    public mutating func define(_ name: String, _ value: IRValue, debug range: SourceRange? = nil) {
        module.definitions.append(IRDefinition(name: name, value: value, debug: range))
    }
}
