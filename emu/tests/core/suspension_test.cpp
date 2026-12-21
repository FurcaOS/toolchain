#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

QuadBuilder forever() {
    QuadBuilder b;
    b.label("loop").op_to(Op::debug, UNDEF, "loop");
    return b;
}

// A peripheral sponsor with the given signal, reserved without a sponsor.
Word peripheral(Machine& m, Word signal) {
    const Word quota = m.reserve(Quad{fix(100), fix(100), fix(100), UNDEF}).value();
    return m.reserve(Quad{SPONSOR_T, quota, signal, NIL}).value();
}

}  // namespace

TEST_CASE("a runaway loop returns E_CPU_LIM under Refill::Never", "[core][sponsor]") {
    Config c;
    c.quota_cycles = 1000;
    c.refill = Refill::never;
    Machine m{c};
    const QuadBuilder b = forever();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("loop")), NIL);
    CHECK(m.run_loop() == fix(E_CPU_LIM));
    CHECK(m.sponsor_cycles(SPONSOR) == fix(0));
    CHECK(m.z(SPONSOR).is_ram());  // the event waits on the root sponsor
    // Without a refill it fails again at once.
    CHECK(m.run_loop() == fix(E_CPU_LIM));
}

TEST_CASE("Refill::Always refills the root sponsor on each run", "[core][sponsor]") {
    Config c;
    c.quota_cycles = 1000;
    Machine m{c};
    const QuadBuilder b = forever();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("loop")), NIL);
    CHECK(m.run_loop() == fix(E_CPU_LIM));
    CHECK(m.run_loop(10) == UNDEF);  // refilled, resumed and runnable
    CHECK(m.sponsor_cycles(SPONSOR).fix() > 900);
}

TEST_CASE("events of a suspended sponsor wait until it resumes", "[core][sponsor]") {
    Machine m;
    QuadBuilder b;
    b.label("beh").end_commit();
    b.load(m);
    const Word per = peripheral(m, fix(E_MSG_LIM));
    const Word a = test::make_actor(m, b.at("beh"));
    const Word ep = m.reserve(Quad{per, a, NIL, NIL}).value();
    m.event_enqueue(ep);
    REQUIRE(m.dispatch_event());
    CHECK(m.z(per) == ep);  // waiting
    CHECK_FALSE(m.e_first().is_ram());
    m.resume_sponsor(per, UNDEF);
    CHECK(m.e_first() == ep);
    CHECK(m.z(per) == NIL);
}

TEST_CASE("events of a stopped sponsor are dropped", "[core][sponsor]") {
    Machine m;
    QuadBuilder b;
    b.label("beh").end_commit();
    b.load(m);
    const Word per = peripheral(m, fix(0));
    const Word a = test::make_actor(m, b.at("beh"));
    m.event_enqueue(m.reserve(Quad{per, a, NIL, NIL}).value());
    REQUIRE(m.dispatch_event());
    CHECK(m.z(per) == NIL);
    CHECK_FALSE(m.e_first().is_ram());
    CHECK_FALSE(m.k_first().is_ram());
}

TEST_CASE("a transaction of a sponsor suspended mid-way is retried later", "[core][sponsor]") {
    Machine m;
    QuadBuilder b;
    b.label("beh").op(Op::debug).end_commit();
    b.load(m);
    const Word per = peripheral(m, UNDEF);
    const Word a = test::make_actor(m, b.at("beh"));
    const Word ep = m.reserve(Quad{per, a, NIL, NIL}).value();
    m.event_enqueue(ep);
    REQUIRE(m.dispatch_event());
    REQUIRE(m.k_first().is_ram());
    m.set_sponsor_signal(per, fix(E_CPU_LIM));
    REQUIRE(m.execute_instruction());
    CHECK_FALSE(m.k_first().is_ram());            // the continuation ended
    CHECK(m.z(per) == ep);                        // the event waits
    CHECK(m.z(Machine::cap_to_ptr(a)) == UNDEF);  // the actor is idle
}
