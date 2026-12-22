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

    /// The largest index that `pick`, `roll`, `drop` and `dup` take: the
    /// machine accepts -32 to +31 (vm.md).
    public static let maxIndex = 31

    /// Emits `op` as the continuation of the open holes. A `pick`, `roll`, `drop` or `dup` that reaches deeper
    /// than `maxIndex` becomes a sequence that sets the top 30 items aside
    /// as one list (`pair 29`) until the item is in reach, and restores
    /// them with `part 29`.
    @discardableResult
    public mutating func emit(_ op: IROp, debug range: SourceRange? = nil) -> InstrID {
        let limit = Self.maxIndex
        switch op {
        case .pick(let n) where n > limit: return emitDeep(n, roll: false, range)
        case .roll(let n) where n > limit: return emitDeep(n, roll: true, range)
        case .roll(let n) where n < -limit: return emitDeepRollDown(-n, range)
        case .drop(let n) where n > limit:
            var left = n
            var last = emitOne(.drop(limit), range)
            left -= limit
            while left > 0 {
                last = emitOne(.drop(min(left, limit)), range)
                left -= limit
            }
            return last
        case .dup(let n) where n > limit:
            // Each `pick n` copies the next of the n items.
            var last = emit(.pick(n), debug: range)
            for _ in 1..<n { last = emit(.pick(n), debug: range) }
            return last
        default:
            return emitOne(op, range)
        }
    }

    /// `pick d` or `roll d` for any depth.
    @discardableResult
    private mutating func emitDeep(_ d: Int, roll: Bool, _ range: SourceRange?) -> InstrID {
        if d <= Self.maxIndex { return emitOne(roll ? .roll(d) : .pick(d), range) }
        emitOne(.pair(29), range)  // the top 30 items as one: the item is 29 nearer
        emitDeep(d - 29, roll: roll, range)
        emitOne(.roll(2), range)
        emitOne(.part(29), range)
        return emitOne(.roll(31), range)  // the item above the 30 again
    }

    /// `roll -n` for any depth: the top item moves below n - 1 others.
    @discardableResult
    private mutating func emitDeepRollDown(_ n: Int, _ range: SourceRange?) -> InstrID {
        if n <= Self.maxIndex { return emitOne(.roll(-n), range) }
        emitOne(.roll(-31), range)  // below the next 30 items
        emitOne(.pair(29), range)  // which become one
        emitOne(.roll(2), range)
        emitDeepRollDown(n - 29, range)
        return emitOne(.part(29), range)
    }

    /// Packs the top `count` items into one value, as `pair (count - 1)`
    /// does when it can reach them; deeper stacks become nested lists of
    /// 30. `unpack` with the same count restores them.
    public mutating func pack(_ count: Int, debug range: SourceRange? = nil) {
        guard count > 1 else { return }
        var k = count
        while k - 1 > Self.maxIndex {
            emitOne(.pair(29), range)
            k -= 29
        }
        emitOne(.pair(k - 1), range)
    }

    public mutating func unpack(_ count: Int, debug range: SourceRange? = nil) {
        guard count > 1 else { return }
        var k = count
        var groups = 0
        while k - 1 > Self.maxIndex {
            groups += 1
            k -= 29
        }
        emitOne(.part(k - 1), range)
        for _ in 0..<groups { emitOne(.part(29), range) }  // each group's list is on top in turn
    }

    @discardableResult
    private mutating func emitOne(_ op: IROp, _ range: SourceRange?) -> InstrID {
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
