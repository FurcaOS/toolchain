#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

QuadBuilder& act(QuadBuilder& b, ActorOp q) {
    return b.op(Op::actor, q);
}

// The actor of the continuation that test::run starts: the first quad.
constexpr Word ME = Word::ram(RAM_BASE_OFS);

}  // namespace

TEST_CASE("actor self pushes the target", "[core][instr][actor]") {
    Machine m;
    QuadBuilder b;
    act(b, ActorOp::self).end_commit();
    REQUIRE(test::run(m, b, 1));
    CHECK(test::stack(m) == V{Machine::ptr_to_cap(ME)});
}

TEST_CASE("actor create makes an actor", "[core][instr][actor]") {
    Machine m;
    QuadBuilder b;
    act(b.push(fix(5)).push(Word::rom(16)), ActorOp::create).end_commit();
    REQUIRE(test::run(m, b, 3));
    const Word cap = test::stack(m).at(0);
    REQUIRE(cap.is_cap());
    CHECK(m.get(cap) == Quad{ACTOR_T, Word::rom(16), fix(5), UNDEF});
}

TEST_CASE("actor create and become need code", "[core][instr][actor]") {
    for (const ActorOp q : {ActorOp::create, ActorOp::become}) {
        Machine m;
        QuadBuilder b;
        act(b.push(fix(5)).push(fix(6)), q).end_commit();
        const auto r = test::run(m, b, 3);
        REQUIRE_FALSE(r);
        CHECK(r.error() == E_NOT_EXE);
    }
}

TEST_CASE("actor send needs a capability, post a sponsor", "[core][instr][actor]") {
    {
        Machine m;
        QuadBuilder b;
        act(b.push(fix(1)).push(fix(2)), ActorOp::send).end_commit();
        const auto r = test::run(m, b, 3);
        REQUIRE_FALSE(r);
        CHECK(r.error() == E_NOT_CAP);
    }
    {
        Machine m;
        QuadBuilder b;
        b.push(NIL).push(fix(1));
        act(act(b, ActorOp::self), ActorOp::post).end_commit();
        const auto r = test::run(m, b, 4);
        REQUIRE_FALSE(r);
        CHECK(r.error() == E_BOUNDS);
    }
}

TEST_CASE("commit applies a send and a become", "[core][instr][txn]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(42));
    act(act(b, ActorOp::self), ActorOp::send);
    act(b.push(fix(7)).push("other"), ActorOp::become);
    b.end_commit().label("other").end_commit();
    REQUIRE(test::run(m, b, 7));
    CHECK(m.ip() == UNDEF);
    REQUIRE(m.e_first().is_ram());
    CHECK(m.get(m.e_first()) == Quad{SPONSOR, Machine::ptr_to_cap(ME), fix(42), NIL});
    CHECK(m.get(ME) == Quad{ACTOR_T, b.at("other"), fix(7), NIL});
}

TEST_CASE("abort discards a send and a become", "[core][instr][txn]") {
    Machine m;
    std::vector<Audit> audits;
    m.set_audit_fn([&](const Audit& a) { audits.push_back(a); });
    QuadBuilder b;
    b.push(fix(42));
    act(act(b, ActorOp::self), ActorOp::send);
    act(b.push(fix(7)).push("other"), ActorOp::become);
    b.push(fix(99)).end_abort().label("other").end_commit();
    REQUIRE(test::run(m, b, 8));
    const Word ep = m.ep();
    CHECK(m.ip() == UNDEF);
    CHECK_FALSE(m.e_first().is_ram());                           // no event reached the queue
    CHECK(m.get(ME) == Quad{ACTOR_T, Word::rom(16), NIL, NIL});  // behavior unchanged
    CHECK(m.z(ep) == UNDEF);                                     // the effect is gone
    REQUIRE(audits.size() == 1);
    CHECK(audits[0].error == E_ABORT);
    CHECK(audits[0].reason == fix(99));
    CHECK(audits[0].actor == Machine::ptr_to_cap(ME));
    CHECK(audits[0].event == ep);
}

TEST_CASE("end stop and unknown end and actor qualifiers", "[core][instr][txn]") {
    for (const auto& [op, q, err] : std::vector<std::tuple<Op, Num, Error>>{
             {Op::end, 0, E_STOP}, {Op::end, 2, E_BOUNDS}, {Op::actor, 5, E_BOUNDS}}) {
        Machine m;
        QuadBuilder b;
        b.op_to(op, fix(q), UNDEF);
        const auto r = test::run(m, b, 1);
        REQUIRE_FALSE(r);
        CHECK(r.error() == err);
    }
}
