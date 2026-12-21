#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"
#include "ufork/core/disasm.hpp"

using namespace ufork;
using test::QuadBuilder;

TEST_CASE("instructions disassemble in assembler notation", "[core][disasm]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(1))                         // ^0010
        .push(fix(-3))                     // ^0011
        .op(Op::msg, fix(0))               // ^0012
        .op(Op::nth, fix(-2))              // ^0013
        .op(Op::alu, AluOp::add)           // ^0014
        .op(Op::cmp, CmpOp::le)            // ^0015
        .op(Op::dict, DictOp::get)         // ^0016
        .op(Op::deque, DequeOp::new_)      // ^0017
        .op(Op::actor, ActorOp::send)      // ^0018
        .op(Op::sponsor, SponsorOp::stop)  // ^0019
        .op(Op::typeq, ACTOR_T)            // ^001a
        .op_to(Op::if_, "t", "t")          // ^001b
        .op(Op::debug)                     // ^001c
        .op(Op::alu, fix(99))              // ^001d
        .op(Op::push, NIL)                 // ^001e
        .label("t")
        .end_abort();  // ^001f
    b.load(m);
    const auto d = [&](Raw ofs) { return disassemble(m, Word::rom(ofs)); };
    CHECK(d(0x10) == "push +1");
    CHECK(d(0x11) == "push -3");
    CHECK(d(0x12) == "msg 0");
    CHECK(d(0x13) == "nth -2");
    CHECK(d(0x14) == "alu add");
    CHECK(d(0x15) == "cmp le");
    CHECK(d(0x16) == "dict get");
    CHECK(d(0x17) == "deque new");
    CHECK(d(0x18) == "actor send");
    CHECK(d(0x19) == "sponsor stop");
    CHECK(d(0x1a) == "typeq #actor_t");
    CHECK(d(0x1b) == "if ^001f");
    CHECK(d(0x1c) == "debug");
    CHECK(d(0x1d) == "alu +99");
    CHECK(d(0x1e) == "push #nil");
    CHECK(d(0x1f) == "end abort");
    CHECK(disassemble(m, NIL) == "<not an instruction>");
}

TEST_CASE("a trace line shows the address, the instruction and the stack", "[core][disasm]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::dup, fix(0)).push(fix(1)).end_commit();
    b.load(m);
    const Word ip = Word::rom(0x11);
    CHECK(trace_line(m, ip, NIL) == "^0011  push +1                stack: empty");
    const Word sp = test::list(m, {fix(1), fix(2), fix(3), fix(4), fix(5)});
    CHECK(format_stack(m, sp) == "+1 +2 +3 +4 ...");
    CHECK(format_stack(m, sp, 5) == "+1 +2 +3 +4 +5");
}
