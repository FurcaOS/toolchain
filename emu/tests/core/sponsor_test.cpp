#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

QuadBuilder& sp(QuadBuilder& b, SponsorOp q) {
    return b.op(Op::sponsor, q);
}

}  // namespace

TEST_CASE("sponsor new has empty quotas", "[core][instr][sponsor]") {
    Machine m;
    QuadBuilder b;
    sp(b, SponsorOp::new_).end_commit();
    REQUIRE(test::run(m, b, 1));
    const Word s = test::stack(m).at(0);
    CHECK(m.typeq(SPONSOR_T, s));
    CHECK(m.sponsor_memory(s) == fix(0));
    CHECK(m.sponsor_events(s) == fix(0));
    CHECK(m.sponsor_cycles(s) == fix(0));
    CHECK(m.sponsor_signal(s) == fix(0));
}

TEST_CASE("sponsor memory, events and cycles move quota", "[core][instr][sponsor]") {
    Machine m;
    const Word root_events = m.sponsor_events(SPONSOR);
    QuadBuilder b;
    sp(b, SponsorOp::new_);
    sp(b.push(fix(5)), SponsorOp::memory);
    sp(b.push(fix(6)), SponsorOp::events);
    sp(b.push(fix(7)), SponsorOp::cycles);
    b.end_commit();
    REQUIRE(test::run(m, b, 7));
    const Word s = test::stack(m).at(0);
    CHECK(m.sponsor_memory(s) == fix(5));
    CHECK(m.sponsor_events(s) == fix(6));
    CHECK(m.sponsor_cycles(s) == fix(7));
    CHECK(m.sponsor_events(SPONSOR) == fix(root_events.fix() - 6));
}

TEST_CASE("sponsor quota transfer is limited by the giver", "[core][instr][sponsor]") {
    Config c;
    c.quota_events = 6;
    Machine m{c};
    QuadBuilder b;
    sp(b, SponsorOp::new_);
    sp(b.push(fix(6)), SponsorOp::events);  // n >= limit
    b.end_commit();
    const auto r = test::run(m, b, 3);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_MSG_LIM);
}

TEST_CASE("sponsor quota operands", "[core][instr][sponsor]") {
    for (const auto& [num, under, err] : std::vector<std::tuple<Word, bool, Error>>{
             {NIL, true, E_NOT_FIX}, {fix(-1), true, E_BOUNDS}, {fix(1), false, E_BOUNDS}}) {
        Machine m;
        QuadBuilder b;
        if (under) sp(b, SponsorOp::new_);
        sp(b.push(num), SponsorOp::memory).end_commit();
        const auto r = test::run(m, b, under ? 3 : 2);
        REQUIRE_FALSE(r);
        CHECK(r.error() == err);
    }
}

TEST_CASE("sponsor reclaim and stop return quota", "[core][instr][sponsor]") {
    for (const SponsorOp q : {SponsorOp::reclaim, SponsorOp::stop}) {
        Machine m;
        QuadBuilder b;
        sp(b, SponsorOp::new_).op(Op::dup, fix(1)).op(Op::dup, fix(1));
        sp(b.push(fix(5)), SponsorOp::cycles);
        b.op(Op::drop, fix(1));
        sp(b, q).end_commit();
        REQUIRE(test::run(m, b, 7));
        const Word s = test::stack(m).at(0);
        CHECK(m.sponsor_cycles(s) == fix(0));
        CHECK(m.sponsor_signal(s) == fix(0));
        // 7 instructions; the 5 given away came back.
        CHECK(m.sponsor_cycles(SPONSOR) == fix(static_cast<Num>(Config{}.quota_cycles) - 7));
    }
}

TEST_CASE("sponsor start releases a control event as the signal", "[core][instr][sponsor]") {
    Machine m;
    const Word ctl_actor = m.reserve(Quad{ACTOR_T, Word::rom(16), NIL, UNDEF}).value();
    const Word ctl = Machine::ptr_to_cap(ctl_actor);
    QuadBuilder b;
    sp(b, SponsorOp::new_).op(Op::dup, fix(1)).push(ctl);
    sp(b, SponsorOp::start).end_commit();
    REQUIRE(test::run(m, b, 4));
    const Word s = test::stack(m).at(0);
    const Word sig = m.sponsor_signal(s);
    REQUIRE(sig.is_ram());
    CHECK(m.get(sig) == Quad{SPONSOR, ctl, s, NIL});
}

TEST_CASE("sponsor start needs an actor and a stopped sponsor", "[core][instr][sponsor]") {
    Machine m;
    QuadBuilder b;
    sp(b, SponsorOp::new_).push(fix(1));
    sp(b, SponsorOp::start).end_commit();
    const auto r = test::run(m, b, 3);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_NOT_CAP);
}

TEST_CASE("an unknown sponsor qualifier is out of bounds", "[core][instr][sponsor]") {
    Machine m;
    QuadBuilder b;
    sp(b, static_cast<SponsorOp>(9)).end_commit();
    const auto r = test::run(m, b, 1);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_BOUNDS);
}

TEST_CASE("cycle quota depletion sets the signal", "[core][quota]") {
    Config c;
    c.quota_cycles = 2;
    Machine m{c};
    QuadBuilder b;
    b.op(Op::debug).op(Op::debug).op(Op::debug).end_commit();
    const auto r = test::run(m, b, 3);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_CPU_LIM);
    CHECK(m.ip() == Word::rom(18));                   // the third instruction did not run
    CHECK_FALSE(m.report_error(SPONSOR, r.error()));  // root sponsor: no controller
    CHECK(m.sponsor_signal(SPONSOR) == fix(E_CPU_LIM));
}

TEST_CASE("memory quota depletion sets the signal", "[core][quota]") {
    Config c;
    c.quota_memory = 1;
    Machine m{c};
    QuadBuilder b;
    b.push(fix(1)).push(fix(2)).end_commit();
    const auto r = test::run(m, b, 2);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_MEM_LIM);
    CHECK_FALSE(m.report_error(SPONSOR, r.error()));
    CHECK(m.sponsor_signal(SPONSOR) == fix(E_MEM_LIM));
}

TEST_CASE("event quota depletion sets the signal", "[core][quota]") {
    Config c;
    c.quota_events = 1;
    Machine m{c};
    REQUIRE(m.charge_event(SPONSOR));
    const auto r = m.charge_event(SPONSOR);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_MSG_LIM);
    CHECK_FALSE(m.report_error(SPONSOR, r.error()));
    CHECK(m.sponsor_signal(SPONSOR) == fix(E_MSG_LIM));
}

TEST_CASE("an error of a peripheral sponsor releases its control event", "[core][quota]") {
    Machine m;
    const Word quota = m.reserve(Quad{fix(0), fix(0), fix(0), UNDEF}).value();
    const Word ctl_actor = m.reserve(Quad{ACTOR_T, Word::rom(16), NIL, UNDEF}).value();
    const Word per = m.reserve(Quad{SPONSOR_T, quota, UNDEF, NIL}).value();
    const Word evt = m.reserve(Quad{SPONSOR, Machine::ptr_to_cap(ctl_actor), per, NIL}).value();
    m.set_sponsor_signal(per, evt);
    CHECK(m.report_error(per, E_MSG_LIM));
    CHECK(m.sponsor_signal(per) == fix(E_MSG_LIM));
    CHECK(m.e_first() == evt);
}
