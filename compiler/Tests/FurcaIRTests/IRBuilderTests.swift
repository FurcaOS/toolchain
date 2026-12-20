import Testing
@testable import FurcaIR

@Suite("IR: model and builder")
struct IRBuilderTests {
    /// The example of uFork `docs/ir.md`: commit when the message is 42.
    @Test("Straight-line code and an 'if' link themselves")
    func handWritten() {
        var builder = IRBuilder(module: IRModule(source: "t.furca"))
        builder.begin()
        let entry = builder.emit(.msg(0))
        builder.emit(.eq(.fixnum(42)))
        let (yes, no) = builder.emitIf()
        builder.resume(yes)
        builder.emit(.end(.commit))
        builder.resume(no)
        builder.emit(.end(.abort))
        builder.define("beh", .instr(entry))
        #expect(IRDumper.dump(builder.module) == """
            define beh = @i0
            i0 [0] msg 0 → i1
            i1 [1] eq 42 → i2
            i2 [1] if → i3, i4
            i3 [0] end commit
            i4 [0] end abort

            """)
    }

    @Test("Flows merge after branches, and loops link back to their head")
    func mergeAndLoop() {
        var builder = IRBuilder(module: IRModule(source: "t.furca"))
        builder.begin()
        builder.emit(.push(.fixnum(0)))            // i
        let head = builder.emit(.dup(1))
        builder.emit(.push(.fixnum(10)))
        builder.emit(.cmp(.lt))
        let (body, exit) = builder.emitIf()
        builder.resume(body)
        builder.emit(.push(.fixnum(1)))
        builder.emit(.alu(.add))
        builder.link(to: head)
        #expect(!builder.isReachable)
        builder.resume(exit)
        builder.emit(.drop(1))
        #expect(builder.depth == 0)
        #expect(builder.module[InstrID(6)].k == .instr(head))
        #expect(builder.module[head].depth == 1)
    }

    @Test("Joined branches continue at one instruction")
    func join() {
        var builder = IRBuilder(module: IRModule(source: "t.furca"))
        builder.begin()
        builder.emit(.push(.true))
        let (yes, no) = builder.emitIf()
        builder.resume(yes)
        builder.emit(.push(.fixnum(1)))
        let afterYes = builder.flow
        builder.resume(no)
        builder.emit(.push(.fixnum(2)))
        builder.merge([afterYes, builder.flow])
        let end = builder.emit(.end(.commit))
        #expect(builder.module[InstrID(2)].k == .instr(end))
        #expect(builder.module[InstrID(3)].k == .instr(end))
        #expect(builder.module[end].depth == 1)
    }

    @Test("Stack effects follow uFork's vm.md", arguments: [
        (IROp.push(.nil), 1), (.drop(2), -2), (.dup(2), 2), (.pick(3), 1), (.roll(-3), 0), (.pair(2), -2),
        (.part(2), 2), (.nth(-1), 0), (.quad(3), -2), (.quad(-3), 2), (.alu(.add), -1), (.alu(.not), 0),
        (.cmp(.eq), -1), (.dict(.get), -1), (.dict(.add), -2), (.actor(.send), -2), (.actor(.post), -3),
        (.actor(.create), -1), (.actor(.become), -2), (.actor(.self), 1), (.msg(0), 1), (.state(1), 1),
    ])
    func stackEffects(_ op: IROp, _ effect: Int) {
        #expect(op.stackEffect == effect)
    }

    @Test("Values: lists, strings, tags, atoms and sites")
    func values() {
        #expect(IRDumper.describe(.string(["h", "i"])) == "[104, 105]")
        #expect(IRValue.string(["h", "i"]) == .pair(.fixnum(104), .pair(.fixnum(105), .nil)))
        #expect(IRDumper.describe(.list([.fixnum(1)], tail: .fixnum(2))) == "(1, 2)")
        #expect(IRDumper.describe(.dict(key: .fixnum(0), value: .false, next: .nil)) == "{0: #f}")
        #expect(IRDumper.describe(.tag(TagRef(block: "Cell#tags", position: 1))) == "tag(Cell#tags+1)")
        #expect(IRDumper.describe(.pair(.atom("pattern"), .site(InstrID(4)))) == "(atom(pattern), site(i4))")
        #expect(IRDumper.describe(.quad(t: .type(.custom(arity: 2)), fields: [.fixnum(1), .fixnum(2)])) == "quad(type/2, 1, 2)")
        #expect(IRDumper.describe(.ref(IRRef(module: "dev", name: "debug_key"))) == "dev.debug_key")
    }
}
