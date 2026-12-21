#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"
#include "ufork/core/instr.hpp"

using namespace ufork;

TEST_CASE("a #pair_t quad is not code", "[core][decode]") {
    const auto r = decode(Quad{PAIR_T, fix(1), NIL, UNDEF});
    REQUIRE_FALSE(r.has_value());
    CHECK(r.error() == E_NOT_EXE);
}

TEST_CASE("unknown op-codes are out of bounds, as in core.rs", "[core][decode]") {
    for (const Word op : {fix(4), fix(12), fix(26), fix(-1), NIL}) {
        const auto r = decode(Quad{INSTR_T, op, UNDEF, UNDEF});
        REQUIRE_FALSE(r.has_value());
        CHECK(r.error() == E_BOUNDS);
    }
}

TEST_CASE("end -1 decodes to end abort", "[core][decode]") {
    const auto r = decode(Quad{INSTR_T, fix(15), fix(-1), UNDEF});
    REQUIRE(r.has_value());
    CHECK(r->op == Op::end);
    CHECK(is_qualifier(r->imm, EndOp::abort));
    CHECK_FALSE(is_qualifier(r->imm, EndOp::commit));
}

TEST_CASE("perform_op runs debug and charges a cycle", "[core][decode]") {
    Machine m;
    test::QuadBuilder b;
    b.op(Op::debug).end_commit();
    b.load(m);
    test::start_continuation(m, Word::rom(16));
    const Word before = m.sponsor_cycles(SPONSOR);
    REQUIRE(m.perform_op(m.ip()).has_value());
    CHECK(m.ip() == Word::rom(17));
    CHECK(m.sponsor_cycles(SPONSOR) == fix(before.fix() - 1));
}

TEST_CASE("perform_op fails on a pair as code", "[core][decode]") {
    Machine m;
    test::QuadBuilder b;
    b.quad(PAIR_T, fix(1), NIL, UNDEF);
    b.load(m);
    test::start_continuation(m, Word::rom(16));
    const auto r = m.perform_op(m.ip());
    REQUIRE_FALSE(r.has_value());
    CHECK(r.error() == E_NOT_EXE);
}
