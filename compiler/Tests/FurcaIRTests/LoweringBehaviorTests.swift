import Testing
@testable import FurcaIR

@Suite("Lowering: actor behaviors")
struct LoweringBehaviorTests {
    static let cell = """
        protocol Cell { on read() -> Any
         on write(v: Any) }
        actor C(var value: Any): Cell {
         on read() -> Any { value }
         on write(v: Any) { value = v }
        }
        """

    @Test("Scenario: selector tag in a handler dispatch")
    func cellTags() {
        let module = lower(Self.cell).module
        #expect(module.tagBlocks == [TagBlock(name: "Cell#tags", members: ["read", "write"])])
        // The dispatch compares the selector with a tag reference, not a number.
        #expect(module.instructions[0].op == .msg(1))
        #expect(module.instructions[1].op == .eq(.tag(TagRef(block: "Cell#tags", position: 0))))
    }

    @Test("Scenario: protocol with at")
    func fixedBase() {
        let text = "protocol Cell at -1 { on cas(old: Any, new: Any) -> Any\n on read() -> Any }\n"
            + "actor C(var value: Any): Cell {\n on read() -> Any { value }\n on cas(old: Any, new: Any) -> Any { value } }"
        let module = lower(text).module
        #expect(module.tagBlocks == [TagBlock(name: "Cell#tags", members: ["cas", "read"], fixedBase: -1)])
        // `cas` is the first member: its tag is the base, -1.
        #expect(module.instructions.contains { $0.op == .eq(.tag(TagRef(block: "Cell#tags", position: 0))) })
    }

    @Test("A behavior replies to the customer and stores assigned fields with 'become'")
    func handlers() {
        #expect(dump(Self.cell) == """
            tags Cell#tags: read, write
            define C = @i0
            i0 [0] msg 1 → i1
            i1 [1] eq tag(Cell#tags+0) → i2
            i2 [1] if → i3, i8
            i3 [0] msg 2 → i4
            i4 [1] state 1 → i5
            i5 [2] pick 2 → i6
            i6 [3] actor send → i7
            i7 [1] end commit
            i8 [0] msg 1 → i9
            i9 [1] eq tag(Cell#tags+1) → i10
            i10 [1] if → i11, i26
            i11 [0] msg -1 → i12
            i12 [1] state 0 → i13
            i13 [2] part 1 → i14
            i14 [3] pick 3 → i15
            i15 [4] roll 2 → i16
            i16 [4] drop 1 → i17
            i17 [3] push #? → i18
            i18 [4] drop 1 → i19
            i19 [3] pick 1 → i20
            i20 [4] push #nil → i21
            i21 [5] roll 2 → i22
            i22 [5] pair 1 → i23
            i23 [4] push C → i24
            i24 [5] actor become → i25
            i25 [3] end commit
            i26 [0] push (atom(no_handler), site(i26)) → i27
            i27 [1] end abort

            """)
    }

    @Test("Selector handlers that no protocol declares form the actor's own block")
    func ownBlock() {
        let module = lower("actor A { on ping() { }\n on pong(n: Fixnum) { } }").module
        #expect(module.tagBlocks == [TagBlock(name: "A#tags", members: ["ping", "pong"])])
        #expect(module.instructions.contains { $0.op == .eq(.tag(TagRef(block: "A#tags", position: 1))) })
    }

    @Test("A pattern handler matches the whole message")
    func patternHandler() {
        let ops = lower("actor Fib { on (cust is Actor, n is Fixnum) { send n to cust } }").module.instructions.map(\.op)
        #expect(ops.prefix(4) == [.msg(0), .pick(1), .typeq(.type(.pair)), .if])
        #expect(ops.contains(.typeq(.type(.actor))))
        #expect(ops.contains(.typeq(.type(.fixnum))))
        #expect(ops.contains(.actor(.send)))
        #expect(ops.suffix(2) == [.push(.pair(.atom("no_handler"), .site(InstrID(23)))), .end(.abort)])
    }

    @Test("The state of a behavior value is the pair-list of its parameters and fields")
    func behaviorValue() {
        let text = "actor Counter(var count: Fixnum) { var step = 1\n on bump() { count += step } }\n"
            + "boot(caps) { let c = create Counter(5) }"
        let module = lower(text).module
        let ops = module.instructions.map(\.op)
        // count, then the field initializer, then nil: a list of two.
        guard let start = ops.firstIndex(of: .push(.fixnum(5))) else {
            Issue.record("no argument")
            return
        }
        #expect(Array(ops[start..<start + 11]) == [
            .push(.fixnum(5)), .push(.fixnum(1)), .push(.nil), .roll(2), .pair(1), .roll(2), .pair(1),
            .push(.ref(IRRef(name: "Counter"))), .pair(1), .part(1), .actor(.create),
        ])
    }
}
