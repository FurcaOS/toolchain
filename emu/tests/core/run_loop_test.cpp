#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

TEST_CASE("an idle machine returns E_OK", "[core][run_loop]") {
    Machine m;
    CHECK(m.run_loop() == fix(E_OK));
    CHECK(m.last_stop() == Stop::idle);
    CHECK(m.last_steps() == 0);
}

TEST_CASE("a finite program runs until idle", "[core][run_loop]") {
    Machine m;
    QuadBuilder b;
    b.label("beh").push(fix(1)).op(Op::drop, fix(1)).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("beh")), NIL);
    CHECK(m.run_loop() == fix(E_OK));
    CHECK(m.last_stop() == Stop::idle);
    CHECK(m.last_steps() == 4);  // one step dispatches the event, three run it
}

TEST_CASE("the step limit ends a run without idleness", "[core][run_loop]") {
    Machine m;
    QuadBuilder b;
    b.label("loop").op_to(Op::debug, UNDEF, "loop");
    b.load(m);
    test::send(m, test::make_actor(m, b.at("loop")), NIL);
    CHECK(m.run_loop(10) == UNDEF);
    CHECK(m.last_stop() == Stop::limit);
    CHECK(m.last_steps() == 10);
    // It can be resumed.
    CHECK(m.run_loop(5) == UNDEF);
    CHECK(m.last_stop() == Stop::limit);
}

TEST_CASE("an error signal of the root sponsor ends the run", "[core][run_loop]") {
    Config c;
    c.quota_memory = 0;
    Machine m{c};
    QuadBuilder b;
    b.label("beh").push(fix(1)).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("beh")), NIL);
    CHECK(m.run_loop() == fix(E_MEM_LIM));
    CHECK(m.last_stop() == Stop::error);
}

TEST_CASE("an abort is audited with reason, actor and event", "[core][run_loop]") {
    Machine m;
    std::vector<Audit> audits;
    m.set_audit_fn([&](const Audit& a) {
        auto copy = a;
        copy.event = m.event_message(a.event);  // the event is freed after the call
        audits.push_back(copy);
    });
    QuadBuilder b;
    b.label("beh").push(fix(17)).end_abort();
    b.load(m);
    const Word a = test::make_actor(m, b.at("beh"));
    test::send(m, a, fix(5));
    CHECK(m.run_loop() == fix(E_OK));
    REQUIRE(audits.size() == 1);
    CHECK(audits[0].error == E_ABORT);
    CHECK(audits[0].reason == fix(17));
    CHECK(audits[0].actor == a);
    CHECK(audits[0].event == fix(5));
}
