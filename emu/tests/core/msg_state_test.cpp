#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

// A list (+1 +2) in RAM, made without a sponsor.
Word list12(Machine& m) {
    const Word tail = m.reserve(Quad{PAIR_T, fix(2), NIL, UNDEF}).value();
    return m.reserve(Quad{PAIR_T, fix(1), tail, UNDEF}).value();
}

V read(Op op, Num n, bool as_list, Word scalar = fix(7)) {
    Machine m;
    const Word value = as_list ? list12(m) : scalar;
    QuadBuilder b;
    b.op(op, fix(n)).end_commit();
    const Word msg = op == Op::msg ? value : NIL;
    const Word state = op == Op::state ? value : NIL;
    REQUIRE(test::run(m, b, 1, msg, state));
    V s = test::stack(m);
    if (n == 0 && as_list && s.size() == 1 && s[0] == value) s[0] = TRUE;  // the whole list
    return s;
}

}  // namespace

TEST_CASE("msg and state on lists", "[core][instr][msg]") {
    for (const Op op : {Op::msg, Op::state}) {
        CHECK(read(op, 0, true) == V{TRUE});
        CHECK(read(op, 1, true) == V{fix(1)});
        CHECK(read(op, 2, true) == V{fix(2)});
        CHECK(read(op, 3, true) == V{UNDEF});
        CHECK(read(op, -2, true) == V{NIL});
        CHECK(read(op, -3, true) == V{UNDEF});
    }
}

TEST_CASE("msg and state on non-list values", "[core][instr][msg]") {
    for (const Op op : {Op::msg, Op::state}) {
        CHECK(read(op, 0, false) == V{fix(7)});
        CHECK(read(op, 1, false) == V{UNDEF});
        CHECK(read(op, -1, false) == V{UNDEF});
        CHECK(read(op, 1, false, NIL) == V{UNDEF});
    }
}

TEST_CASE("msg checks its index operand", "[core][instr][msg]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::state, fix(40)).end_commit();
    const auto r = test::run(m, b, 1);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_BOUNDS);
}
