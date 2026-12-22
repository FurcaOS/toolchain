import Testing
@testable import FurcaIR

@Suite("Lowering: functions")
struct LoweringFunctionTests {
    @Test("A call pushes the arguments and the return address; the function returns with 'jump'")
    func call() {
        #expect(dump("fn sq(x: Fixnum) -> Fixnum = x * x\nfn f() -> Fixnum = sq(3) + 1") == """
            define sq = @i0
            define f = @i7
            i0 [2] pick 2 → i1
            i1 [3] pick 3 → i2
            i2 [4] alu mul → i3
            i3 [3] roll -3 → i4
            i4 [3] roll -2 → i5
            i5 [3] drop 1 → i6
            i6 [2] jump
            i7 [1] push 3 → i8
            i8 [2] push @i9 → sq
            i9 [2] push 1 → i10
            i10 [3] alu add → i11
            i11 [2] roll -2 → i12
            i12 [2] jump

            """)
    }

    @Test("'&&' and '||' short-circuit with 'if'; '!' compares with #f")
    func logic() {
        let ops = lower("fn f(a: Fixnum, b: Fixnum) -> Bool = a < b && b != 0 || !(a == 1)").module.instructions.map(\.op)
        #expect(ops.prefix(5) == [.pick(3), .pick(3), .cmp(.lt), .dup(1), .if])
        #expect(ops.contains(.cmp(.ne)))
        #expect(ops.contains(.eq(.false)))
    }

    @Test("Operators map to alu and cmp", arguments: [
        ("+", AluOp.add), ("-", .sub), ("*", .mul), ("/", .div), ("&", .and), ("|", .or), ("^", .xor),
        ("<<", .lsl), (">>", .asr), (">>>", .lsr),
    ])
    func alu(_ op: String, _ alu: AluOp) {
        let ops = lower("fn f(a: Fixnum, b: Fixnum) -> Fixnum = a \(op) b").module.instructions.map(\.op)
        #expect(ops[2] == .alu(alu))
    }

    @Test("A call where flows join, as in 'a && g(b)', gets its return address")
    func returnIntoJoin() {
        let module = lower("fn g(x: Fixnum) -> Bool = x > 0\nfn f(a: Bool, b: Fixnum) -> Bool = a && g(b)").module
        let ops = module.instructions.map(\.op)
        #expect(!ops.contains(.push(.undef)))
        // The return address is the instruction that the `&&` joins at.
        guard let push = ops.firstIndex(where: { if case .push(.instr) = $0 { true } else { false } }),
              case .push(.instr(let target)) = ops[push] else {
            Issue.record("no return address")
            return
        }
        #expect(module.instructions.contains { $0.op == .if && $0.f == .instr(target) })
    }

    @Test("Stack indices beyond 31 become sequences that set 30 items aside (vm.md: -32 to +31)")
    func deepStack() {
        let params = (0..<40).map { "a\($0): Fixnum" }.joined(separator: ", ")
        let (module, errors) = lower("fn wide(\(params)) -> Fixnum {\n var s = a0\n s = a39\n s + a20\n}")
        #expect(errors.isEmpty, "\(errors)")
        for op in module.instructions.map(\.op) {
            switch op {
            case .pick(let n), .roll(let n), .drop(let n), .dup(let n), .pair(let n), .part(let n):
                #expect((-32...31).contains(n), "\(op)")
            default:
                break
            }
        }
        #expect(module.instructions.contains { $0.op == .pair(29) })
    }

    @Test("A local function takes the variables it captures as parameters after its own")
    func liftedLocalFunction() {
        let (module, errors) = lower("""
            fn outer(p: Fixnum) -> Fixnum {
                fn inner(x: Fixnum) -> Fixnum = p * 10 + x
                let f = inner
                inner(1) + f(2)
            }
            """)
        #expect(errors.isEmpty, "\(errors)")
        // `inner` reads `p` as its second argument, under the return address.
        let ops = module.instructions.map(\.op)
        #expect(!ops.contains(.push(.ref(IRRef(name: "p")))))  // not a top-level name
        #expect(ops.contains(.part(1)))  // the closure's code unpacks its environment
    }

    @Test("'/' keeps the quotient and '%' the remainder that 'alu div' leaves (vm.md: n d -> r q)")
    func division() {
        let quotient = lower("fn f(a: Fixnum, b: Fixnum) -> Fixnum = a / b").module.instructions
        #expect(quotient.map(\.op)[2...4] == [.alu(.div), .roll(2), .drop(1)])
        #expect(quotient[5].depth == quotient[2].depth - 1)
        let remainder = lower("fn f(a: Fixnum, b: Fixnum) -> Fixnum = a % b").module.instructions.map(\.op)
        #expect(remainder[2...3] == [.alu(.div), .drop(1)])
        let assigned = lower("fn f(a: Fixnum) -> Fixnum {\n var x = a\n x %= 3\n x\n}").module.instructions.map(\.op)
        #expect(assigned.contains(.alu(.div)) && !assigned.contains(.alu(.mul)))
    }

    @Test("'is' tests the type with 'typeq'")
    func typeTest() {
        let ops = lower("fn f(x: Any) -> Bool = x is Fixnum").module.instructions.map(\.op)
        #expect(ops.prefix(2) == [.pick(2), .typeq(.type(.fixnum))])
    }

    @Test("A lambda is a closure 'code,env'; a call of a function value enters it with 'jump'")
    func lambda() {
        let text = "fn apply(g: fn(Fixnum) -> Fixnum, x: Fixnum) -> Fixnum = g(x)\n"
            + "fn f(k: Fixnum) -> Fixnum = apply(fn (y) => y + k, 2)"
        #expect(dump(text) == """
            define apply = @i0
            define f = @i9
            i0 [3] pick 2 → i1
            i1 [4] push @i5 → i2
            i2 [5] pick 5 → i3
            i3 [6] part 1 → i4
            i4 [7] jump
            i5 [4] roll -4 → i6
            i6 [4] roll -3 → i7
            i7 [4] drop 2 → i8
            i8 [2] jump
            i9 [2] pick 2 → i10
            i10 [3] push #nil → i11
            i11 [4] roll 2 → i12
            i12 [4] pair 1 → i22
            i13 [3] part 1 → i14
            i14 [4] pick 4 → i15
            i15 [5] pick 2 → i16
            i16 [6] alu add → i17
            i17 [5] roll -5 → i18
            i18 [5] drop 2 → i19
            i19 [3] roll -2 → i20
            i20 [3] drop 1 → i21
            i21 [2] jump
            i22 [3] push @i13 → i23
            i23 [4] pair 1 → i24
            i24 [3] push 2 → i25
            i25 [4] push @i26 → apply
            i26 [3] roll -3 → i27
            i27 [3] roll -2 → i28
            i28 [3] drop 1 → i29
            i29 [2] jump

            """)
    }

    @Test("A named function as a value is a closure that drops its environment")
    func functionValue() {
        let text = "fn inc(x: Fixnum) -> Fixnum = x + 1\nfn apply(g: fn(Fixnum) -> Fixnum) -> Fixnum = g(1)\n"
            + "fn f() -> Fixnum = apply(inc)"
        let (module, errors) = lower(text)
        #expect(errors == [])
        guard case .pair(.instr(let entry), .nil)? = module.definition(named: "inc.closure")?.value else {
            Issue.record("no closure of inc")
            return
        }
        #expect(module[entry].op == .drop(1))
        #expect(module[entry].k == .value(.ref(IRRef(name: "inc"))))
    }

    @Test("Pipes and locals")
    func pipesAndLocals() {
        let pipe = lower("fn twice(x: Fixnum) -> Fixnum = 2 * x\nfn f() -> Fixnum = 3 |> twice").module
        #expect(pipe.instructions[8].k == .value(.ref(IRRef(name: "twice"))))
        #expect(dump("fn f(a: Fixnum) -> Fixnum { let b = a + 1\n return b * 2 }") == """
            define f = @i0
            i0 [2] pick 2 → i1
            i1 [3] push 1 → i2
            i2 [4] alu add → i3
            i3 [3] pick 1 → i4
            i4 [4] push 2 → i5
            i5 [5] alu mul → i6
            i6 [4] roll -4 → i7
            i7 [4] drop 1 → i8
            i8 [3] roll -2 → i9
            i9 [3] drop 1 → i10
            i10 [2] jump

            """)
    }
}
