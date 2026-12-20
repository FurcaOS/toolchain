import FurcaTestSupport
import Testing
@testable import FurcaIR

@Suite("Lowering: control flow and patterns")
struct LoweringControlTests {
    @Test("Scenario: failed pattern")
    func failedPattern() throws {
        let (module, errors) = lower(try Fixtures.hello.text())
        #expect(errors == [])
        // The test of the pattern, then the failure branch.
        guard let test = module.instructions.firstIndex(where: { $0.op == .typeq(.type(.actor)) }) else {
            Issue.record("no type test of the pattern")
            return
        }
        guard case .instr(let failure)? = module.instructions[test + 1].f else {
            Issue.record("no failure branch")
            return
        }
        #expect(module[failure].op == .push(.pair(.atom("pattern"), .site(failure))))
        guard case .instr(let next)? = module[failure].k else {
            Issue.record("the failure branch does not continue")
            return
        }
        #expect(module[next].op == .end(.abort))
    }

    @Test("'if' branches join after both")
    func ifExpression() {
        #expect(dump("fn f(n: Fixnum) -> Fixnum = if n < 0 { 0 } else { n }") == """
            define f = @i0
            i0 [2] pick 2 → i1
            i1 [3] push 0 → i2
            i2 [4] cmp lt → i3
            i3 [3] if → i4, i5
            i4 [2] push 0 → i6
            i5 [2] pick 2 → i6
            i6 [3] roll -3 → i7
            i7 [3] roll -2 → i8
            i8 [3] drop 1 → i9
            i9 [2] jump

            """)
    }

    @Test("'while' links back to its condition; 'continue' and 'break' leave the body")
    func whileLoop() {
        let text = "fn f(n: Fixnum) -> Fixnum { var i = 0\n var s = 0\n while i < n { i += 1\n if i == 3 { continue }\n"
            + " if i == 5 { break }\n s += i }\n return s }"
        let module = lower(text).module
        let head = InstrID(2)
        #expect(module[head].op == .pick(2))
        // `continue` goes to the head, `break` to the exit, the end of the
        // body back to the head.
        #expect(module[InstrID(15)].op == .if && module[InstrID(15)].k == .instr(head))
        #expect(module[InstrID(21)].op == .if && module[InstrID(21)].k == .instr(InstrID(29)))
        #expect(module[InstrID(28)].k == .instr(head))
        #expect(module[InstrID(5)].f == .instr(InstrID(29)))
    }

    @Test("'for' walks a list with a cursor")
    func forLoop() {
        let ops = lower("fn f(xs: List<Fixnum>) -> Fixnum { var s = 0\n for x in xs { s += x }\n return s }")
            .module.instructions.map(\.op)
        #expect(ops[2...6] == [.dup(1), .typeq(.type(.pair)), .if, .dup(1), .nth(1)])
        #expect(ops.contains(.nth(-1)))
    }

    @Test("'match' tests the arms in order and aborts with #pattern at the end")
    func match() {
        let module = lower("enum E { case A, B(v: Fixnum) }\nfn f(e: E) -> Fixnum = match e { A => 0, B(v) => v }").module
        let ops = module.instructions.map(\.op)
        #expect(ops.contains(.eq(.ref(IRRef(name: "E.A")))))
        #expect(ops.contains(.typeq(.ref(IRRef(name: "E.B.type")))))
        #expect(ops.contains(.quad(-2)))
        #expect(ops.contains { if case .push(.pair(.atom("pattern"), .site)) = $0 { true } else { false } })
    }

    @Test("List patterns test pairs and nil; 'if let' tests undef")
    func listAndOptional() {
        let list = lower("fn f(xs: List<Fixnum>) -> Fixnum = match xs { [] => 0, [x, ...r] => x }").module.instructions.map(\.op)
        #expect(list[1...3] == [.pick(1), .eq(.nil), .if])
        #expect(list.contains(.nth(-1)))
        let optional = lower("fn f(x: Fixnum?) -> Fixnum { if let y = x { return y }\n return 0 }").module.instructions.map(\.op)
        #expect(optional[1...3] == [.pick(1), .eq(.undef), .if])
    }

    @Test("A failed 'assert' aborts with #assert; an index past the end with #index")
    func generatedAborts() {
        let assert = lower("test \"t\" { assert 1 == 1 }").module.instructions.map(\.op)
        #expect(assert.contains { if case .push(.pair(.atom("assert"), .site)) = $0 { true } else { false } })
        let index = lower("fn f(xs: List<Fixnum>) -> Fixnum = xs[2]").module.instructions.map(\.op)
        #expect(index.contains(.nth(-2)))
        #expect(index.contains { if case .push(.pair(.atom("index"), .site)) = $0 { true } else { false } })
    }
}
