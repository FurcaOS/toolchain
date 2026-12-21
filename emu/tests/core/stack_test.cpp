#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;

TEST_CASE("the builder writes instructions and resolves labels", "[core][builder]") {
    Machine m;
    test::QuadBuilder b;
    b.push(fix(1)).op_to(Op::if_, "yes", "no").label("yes").end_commit().label("no").end_abort();
    b.load(m);
    CHECK(m.get(Word::rom(16)) == Quad{INSTR_T, fix(2), fix(1), Word::rom(17)});
    CHECK(m.get(Word::rom(17)) == Quad{INSTR_T, fix(3), Word::rom(18), Word::rom(19)});
    CHECK(m.get(Word::rom(18)) == Quad{INSTR_T, fix(15), fix(1), UNDEF});
    CHECK(b.at("no") == Word::rom(19));
}

TEST_CASE("push and pop on a continuation's stack", "[core][stack]") {
    Machine m;
    const Word kp = test::start_continuation(m, Word::rom(16));
    CHECK(m.kp() == kp);
    CHECK(m.sp() == NIL);
    REQUIRE(m.stack_push(fix(1)).has_value());
    REQUIRE(m.stack_push(fix(2)).has_value());
    CHECK(m.stack_peek() == fix(2));
    CHECK(m.stack_pop() == fix(2));
    CHECK(m.stack_pop() == fix(1));
    CHECK(m.stack_pop() == UNDEF);  // underflow
    CHECK(m.stack_peek() == UNDEF);
    CHECK(m.fault() == E_OK);
}

TEST_CASE("pushing is charged to the event's sponsor", "[core][stack]") {
    Config c;
    c.quota_memory = 2;
    Machine m{c};
    test::start_continuation(m, Word::rom(16));
    REQUIRE(m.stack_push(fix(1)).has_value());
    REQUIRE(m.stack_push(fix(2)).has_value());
    CHECK(m.sponsor_memory(SPONSOR) == fix(0));
    const auto r = m.stack_push(fix(3));
    REQUIRE_FALSE(r.has_value());
    CHECK(r.error() == E_MEM_LIM);
}
