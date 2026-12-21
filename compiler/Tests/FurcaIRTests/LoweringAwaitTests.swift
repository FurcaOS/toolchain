import Testing
@testable import FurcaIR

@Suite("Lowering: await")
struct LoweringAwaitTests {
    static let counter = """
        actor Counter(var count: Fixnum) {
            on get() -> Fixnum { count }
            on add(n: Fixnum, m: Fixnum) -> Fixnum { count + n + m }
        }

        """

    /// The continuation keeps the whole stack as its state and gets it
    /// back with `state 0` and `part`; a service receives `k,args`.
    @Test("A service 'await': the stack becomes the state of the continuation actor")
    func service() {
        #expect(dump("boot(caps) {\n let s is Actor = caps[1]\n let n = await s(5)\n send n to s\n}") == """
            export define boot = @i0
            i0 [0] msg 0 → i1
            i1 [1] actor self → i2
            i2 [2] pick 2 → i3
            i3 [3] push 1 → i4
            i4 [4] dict get → i5
            i5 [3] pick 1 → i6
            i6 [4] typeq #actor_t → i7
            i7 [4] if → i10, i8
            i8 [3] push (atom(pattern), site(i8)) → i9
            i9 [4] end abort
            i10 [3] dup 3 → i11
            i11 [6] pair 2 → i12
            i12 [4] push @i21 → i13
            i13 [5] actor create → i14
            i14 [4] pick 1 → i15
            i15 [5] push 5 → i16
            i16 [6] roll 2 → i17
            i17 [6] pair 1 → i18
            i18 [5] pick 3 → i19
            i19 [6] actor send → i20
            i20 [4] end commit
            i21 [0] state 0 → i22
            i22 [1] part 2 → i23
            i23 [3] msg 0 → i24
            i24 [4] pick 1 → i25
            i25 [5] pick 3 → i26
            i26 [6] actor send → i27
            i27 [4] push #? → i28
            i28 [5] roll -3 → i29
            i29 [5] drop 2 → i30
            i30 [3] drop 1 → i31
            i31 [2] end commit

            """)
    }

    @Test("A service without arguments receives just 'k'")
    func serviceWithoutArguments() {
        let ops = lower("boot(caps) {\n let k is Service<Undef, Fixnum> = caps[1]\n let t = await k()\n}").module
            .instructions.map(\.op)
        guard let create = ops.firstIndex(of: .actor(.create)) else {
            Issue.record("no create")
            return
        }
        #expect(ops[create + 1...create + 4] == [.pick(1), .pick(3), .actor(.send), .end(.commit)])
    }

    @Test("A selector 'await' sends 'tag,k,request' and checks the reply")
    func selector() {
        let (module, errors) = lower(Self.counter + "boot(caps) {\n let c = create Counter(0)\n let n = await c.add(1, 2)\n}")
        #expect(errors == [])
        let ops = module.instructions.map(\.op)
        guard let send = ops.lastIndex(of: .actor(.send)), let create = ops[..<send].lastIndex(of: .actor(.create))
        else {
            Issue.record("no send")
            return
        }
        // tag, k, then the request 1,2, then tag,(k,(1,2)), then the target.
        #expect(ops[create + 1] == .push(.tag(TagRef(block: "Counter#tags", position: 1))))
        #expect(ops[create + 2] == .pick(2))
        #expect(ops[create + 3..<create + 5] == [.push(.fixnum(1)), .push(.fixnum(2))])
        // The reply is checked when it arrives (§4.10).
        guard let reply = ops[send...].firstIndex(of: .msg(0)) else {
            Issue.record("no reply")
            return
        }
        #expect(ops[reply + 1..<reply + 4] == [.dup(1), .typeq(.type(.fixnum)), .if])
    }

    @Test("A requestor 'await' sends 'to_cancel,k,input'; without 'else' a failure aborts with the error")
    func requestor() {
        let ops = lower("boot(caps) {\n let r is Requestor<Fixnum, Bool> = caps[1]\n let ok = await r(7)\n}").module
            .instructions.map(\.op)
        guard let create = ops.firstIndex(of: .actor(.create)) else {
            Issue.record("no create")
            return
        }
        #expect(ops[create + 1..<create + 4] == [.push(.undef), .pick(2), .push(.fixnum(7))])
        guard let head = ops.firstIndex(of: .msg(1)) else {
            Issue.record("no reply test")
            return
        }
        #expect(ops[head + 1] == .if)
        #expect(ops.contains(.msg(-1)))
        #expect(ops.filter { $0 == .end(.abort) }.count == 3)  // the pattern, the failure, the reply type
    }

    @Test("'else err' binds the error and runs its block")
    func requestorElse() {
        let text = "boot(caps) {\n let r is Requestor<Fixnum, Fixnum> = caps[1]\n let d is Actor = caps[0]\n"
            + " let n = await r(7) else err { send err to d\n return }\n send n to d\n}"
        let (module, errors) = lower(text)
        #expect(errors == [])
        let ops = module.instructions.map(\.op)
        guard let head = ops.firstIndex(of: .msg(1)), let error = ops[head...].firstIndex(of: .msg(-1)) else {
            Issue.record("no failure branch")
            return
        }
        // The failure branch sends the error, which is on top, and commits.
        #expect(ops[error + 1] == .pick(1))
        #expect(ops[error...].contains(.end(.commit)))
    }

    /// Rule 4: in the continuation, `self` is the original actor and the
    /// fields are the copies taken at the `await`. Fields assigned before
    /// the `await` are stored there, and only in the original actor.
    @Test("A handler that awaits keeps 'self' and its fields on the stack")
    func handlerState() {
        let text = Self.counter + "actor A(c: Counter, var n: Fixnum) {\n on go() -> Bool {\n n += 1\n"
            + " let x = await c.get()\n self == c\n }\n}"
        let (module, errors) = lower(text)
        #expect(errors == [])
        let ops = module.instructions.map(\.op)
        guard let entry = module.definitions.first(where: { $0.name == "A" }), case .instr(let start) = entry.value
        else {
            Issue.record("no behavior A")
            return
        }
        // The customer, `self`, then the fields from the state.
        let s = start.index
        #expect(ops[s + 3...s + 6] == [.msg(2), .actor(.self), .state(0), .part(2)])
        // At the await and at the end, `become` stores the fields only
        // when `self` is the original actor.
        let guarded: [IROp] = [.actor(.self), .pick(6), .cmp(.eq), .if]
        #expect(ops.filter { $0 == .actor(.become) }.count == 2)
        let send = ops[(s + 3)...].firstIndex(of: .actor(.send))!
        #expect(Array(ops[send + 1...send + 4]) == guarded)
        // The continuation restores the five items and reads `self` from
        // its slot: `self == c` is `pick 5`, `pick 3`, `cmp eq`.
        guard let restore = ops[send...].firstIndex(of: .part(4)) else {
            Issue.record("no continuation")
            return
        }
        #expect(ops[restore - 1] == .state(0))
        #expect(ops[restore + 7...restore + 9] == [.pick(5), .pick(3), .cmp(.eq)])
    }
}
