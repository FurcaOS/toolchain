#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

// Steps the scheduler until both queues are empty; false if it never stops.
bool drain(Machine& m, int max_steps = 10000) {
    for (int i = 0; i < max_steps; ++i) {
        if (!m.k_first().is_ram() && !m.e_first().is_ram()) return true;
        REQUIRE(m.execute_instruction());
        REQUIRE(m.dispatch_event());
    }
    return false;
}

// A behavior that logs each message (n . peer) in its state, and while n is
// not 0 sends (n-1 . self) to the peer.
QuadBuilder ping_pong() {
    QuadBuilder b;
    b.label("beh");
    b.op(Op::state, fix(0)).op(Op::msg, fix(1)).op(Op::pair, fix(1));
    b.push("beh").op(Op::actor, ActorOp::become);
    b.op(Op::msg, fix(1)).op_to(Op::if_, "cont", "done");
    b.label("cont");
    b.op(Op::actor, ActorOp::self).op(Op::msg, fix(1)).push(fix(1)).op(Op::alu, AluOp::sub);
    b.op(Op::pair, fix(1)).op(Op::msg, fix(-1)).op(Op::actor, ActorOp::send).end_commit();
    b.label("done").end_commit();
    return b;
}

}  // namespace

namespace {

// The tests read actors that only the host refers to, so the collector does
// not run between transactions here (gc_free_divisor 0).
Config keep_all() {
    Config c;
    c.gc_free_divisor = 0;
    return c;
}

}  // namespace

TEST_CASE("two actors exchange messages in order", "[core][scheduler]") {
    Machine m{keep_all()};
    const QuadBuilder b = ping_pong();
    b.load(m);
    const Word a = test::make_actor(m, b.at("beh"));
    const Word c = test::make_actor(m, b.at("beh"));
    test::send(m, a, test::list(m, {fix(4)}, c));
    REQUIRE(drain(m));
    CHECK(test::items(m, m.y(a)) == V{fix(0), fix(2), fix(4)});
    CHECK(test::items(m, m.y(c)) == V{fix(1), fix(3)});
    CHECK(m.z(a) == UNDEF);  // both idle again
    CHECK(m.z(c) == UNDEF);
}

TEST_CASE("events to a busy actor wait in its inbox, in order", "[core][scheduler]") {
    Machine m{keep_all()};
    QuadBuilder b;
    // Logs the message, after a few instructions of delay.
    b.label("log").op(Op::debug).op(Op::debug).op(Op::state, fix(0)).op(Op::msg, fix(0));
    b.op(Op::pair, fix(1)).push("log").op(Op::actor, ActorOp::become).end_commit();
    b.load(m);
    const Word a = test::make_actor(m, b.at("log"));
    for (int i = 1; i <= 3; ++i)
        test::send(m, a, fix(i));
    REQUIRE(drain(m));
    CHECK(test::items(m, m.y(a)) == V{fix(3), fix(2), fix(1)});
}

TEST_CASE("a finished transaction frees its stack, event and continuation", "[core][scheduler]") {
    Machine m;
    QuadBuilder b;
    b.label("beh").push(fix(1)).push(fix(2)).end_commit();
    b.load(m);
    const Word a = test::make_actor(m, b.at("beh"));
    test::send(m, a, NIL);
    const auto free_before = m.free_count();
    REQUIRE(drain(m));
    // event, effect, continuation and two stack pairs went to the free list
    CHECK(m.free_count() == free_before + 5);
}

TEST_CASE("an error aborts the transaction and goes to the audit function", "[core][scheduler]") {
    Machine m;
    std::vector<Audit> audits;
    m.set_audit_fn([&](const Audit& x) { audits.push_back(x); });
    QuadBuilder b;
    b.label("beh").quad(INSTR_T, fix(4), UNDEF, UNDEF);  // an unknown op-code
    b.load(m);
    const Word a = test::make_actor(m, b.at("beh"));
    test::send(m, a, NIL);
    REQUIRE(drain(m));
    REQUIRE(audits.size() == 1);
    CHECK(audits[0].error == E_BOUNDS);
    CHECK(audits[0].reason == fix(E_BOUNDS));
    CHECK(audits[0].actor == a);
    CHECK(m.sponsor_signal(SPONSOR) != fix(E_BOUNDS));  // not a signal
}
