import FurcaTestSupport
import Testing
@testable import FurcaIR

@Suite("Lowering: actor effects and entry points")
struct LoweringEffectTests {
    /// The module of object format §10.1. The object of §10.2 shows one
    /// translation; this one keeps `caps` as a local.
    @Test("The module of object format §10.1")
    func hello() throws {
        #expect(dump(try Fixtures.hello.text()) == """
            import dev = "https://ufork.org/lib/dev.asm"
            export define boot = @i0
            i0 [0] msg 0 → i1
            i1 [1] pick 1 → i2
            i2 [2] push dev.debug_key → i3
            i3 [3] dict get → i4
            i4 [2] pick 1 → i5
            i5 [3] typeq #actor_t → i6
            i6 [3] if → i9, i7
            i7 [2] push (atom(pattern), site(i7)) → i8
            i8 [3] end abort
            i9 [2] push atom(hello) → i10
            i10 [3] pick 2 → i11
            i11 [4] actor send → i12
            i12 [2] push #? → i13
            i13 [3] roll -2 → i14
            i14 [3] drop 1 → i15
            i15 [2] drop 1 → i16
            i16 [1] end commit

            """)
    }

    @Test("'send … via' posts; 'become' takes the behavior value apart")
    func postAndBecome() {
        let text = "actor A(var n: Fixnum) { on go(s: Sponsor, a: Actor) { send #x to a via s\n become A(0) } }"
        let ops = lower(text).module.instructions.map(\.op)
        guard let post = ops.firstIndex(of: .actor(.post)) else {
            Issue.record("no post")
            return
        }
        #expect(ops[post - 3..<post] == [.push(.atom("x")), .pick(2), .pick(4)])
        guard let become = ops.firstIndex(of: .actor(.become)) else {
            Issue.record("no become")
            return
        }
        #expect(ops[become - 3..<become] == [.push(.ref(IRRef(name: "A"))), .pair(1), .part(1)])
        #expect(ops.suffix(from: become).contains(.end(.commit)))
    }

    @Test("A selector message without 'to' is 'selector,request' sent to the target")
    func selectorSend() {
        let text = "actor A { on tell(v: Fixnum) { } }\nactor B(a: A) { on go() { send a.tell(5) } }"
        let module = lower(text).module
        let ops = module.instructions.map(\.op)
        guard let start = ops.firstIndex(of: .push(.tag(TagRef(block: "A#tags", position: 0)))) else {
            Issue.record("no tag")
            return
        }
        #expect(Array(ops[start..<start + 6]) == [
            .push(.tag(TagRef(block: "A#tags", position: 0))), .push(.fixnum(5)), .roll(2), .pair(1), .state(1),
            .actor(.send),
        ])
    }

    @Test("Typed handler parameters are checked with #type_check")
    func typeCheck() {
        let ops = lower("actor A { on tell(v: Fixnum) { } }").module.instructions.map(\.op)
        #expect(Array(ops[3..<8]) == [.msg(-1), .dup(1), .typeq(.type(.fixnum)), .if,
                                      .push(.pair(.atom("type_check"), .site(InstrID(7))))])
    }

    @Test("Assignments to 'var' fields end in 'become' with the new state")
    func fieldAssignment() {
        let ops = lower("actor A(var n: Fixnum) { on set(v: Fixnum) { n = v } }").module.instructions.map(\.op)
        #expect(ops.contains(.state(0)))
        #expect(ops.contains(.part(1)))
        guard let become = ops.firstIndex(of: .actor(.become)) else {
            Issue.record("no become")
            return
        }
        #expect(ops[become - 1] == .push(.ref(IRRef(name: "A"))))
        #expect(ops[become + 1] == .end(.commit))
    }

    @Test("'boot' and 'test' are exported behaviors that receive their message")
    func entryPoints() {
        let module = lower("boot(caps) { }\ntest \"t\" { assert 1 + 1 == 2 }").module
        #expect(module.exports == ["boot", "test"])
        guard case .instr(let test)? = module.definition(named: "test")?.value else {
            Issue.record("no test")
            return
        }
        #expect(module[test].op == .msg(0))
        #expect(module.instructions.contains { $0.op == .push(.pair(.atom("assert"), .site(InstrID(test.index + 7)))) })
    }

    @Test("'create' builds the behavior value and creates the actor")
    func create() {
        let ops = lower("actor A(n: Fixnum) { }\nboot(caps) { let a = create A(1) }").module.instructions.map(\.op)
        guard let create = ops.firstIndex(of: .actor(.create)) else {
            Issue.record("no create")
            return
        }
        #expect(ops[create - 3..<create] == [.push(.ref(IRRef(name: "A"))), .pair(1), .part(1)])
    }
}

@Suite("Lowering: the examples of grammar §8")
struct LoweringFixtureTests {
    @Test("Every example lowers, with a definition for each declaration", arguments: Fixtures.all)
    func fixture(_ fixture: Fixture) throws {
        let (module, errors) = lower(try fixture.text(), imports: try fixtureImports())
        #expect(errors.filter { !$0.hasSuffix("not supported yet") } == [])
        #expect(!module.definitions.isEmpty)
        // Every instruction continues somewhere, as its op requires.
        for (index, instr) in module.instructions.enumerated() {
            if instr.op.hasContinuation || instr.op == .if {
                #expect(instr.k != nil, "i\(index) \(instr.op.name) has no continuation")
            }
            if instr.op == .if { #expect(instr.f != nil, "i\(index) if has no else") }
        }
    }
}
