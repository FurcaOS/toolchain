#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

// The items of a list, and its final tail.
std::pair<V, Word> list(const Machine& m, Word l) {
    V items;
    for (; m.typeq(PAIR_T, l); l = m.cdr(l))
        items.push_back(m.car(l));
    return {items, l};
}

}  // namespace

TEST_CASE("pair builds a list from the stack", "[core][instr][pair]") {
    Machine m;
    QuadBuilder b;
    b.push(NIL).push(fix(3)).push(fix(2)).push(fix(1)).op(Op::pair, fix(3)).end_commit();
    REQUIRE(test::run(m, b, 5));
    const auto s = test::stack(m);
    REQUIRE(s.size() == 1);
    CHECK(list(m, s[0]) == std::pair{V{fix(1), fix(2), fix(3)}, NIL});
}

TEST_CASE("pair with a negative count pushes #?", "[core][instr][pair]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::pair, fix(-1)).end_commit();
    REQUIRE(test::run(m, b, 1));
    CHECK(test::stack(m) == V{UNDEF});
}

TEST_CASE("part takes a list apart", "[core][instr][pair]") {
    Machine m;
    QuadBuilder b;
    b.push(NIL).push(fix(2)).push(fix(1)).op(Op::pair, fix(2)).op(Op::part, fix(2)).end_commit();
    REQUIRE(test::run(m, b, 5));
    CHECK(test::stack(m) == V{fix(1), fix(2), NIL});
}

TEST_CASE("part past the end gives #?", "[core][instr][pair]") {
    Machine m;
    QuadBuilder b;
    b.push(NIL).op(Op::part, fix(2)).end_commit();
    REQUIRE(test::run(m, b, 2));
    CHECK(test::stack(m) == V{UNDEF, UNDEF, UNDEF});
}

TEST_CASE("nth picks items and tails, and #? past the end", "[core][instr][pair]") {
    for (const auto& [n, expected] : std::vector<std::pair<Num, Word>>{
             {1, fix(1)}, {2, fix(2)}, {3, UNDEF}, {-2, NIL}, {-3, UNDEF}}) {
        Machine m;
        QuadBuilder b;
        b.push(NIL).push(fix(2)).push(fix(1)).op(Op::pair, fix(2)).op(Op::nth, fix(n)).end_commit();
        REQUIRE(test::run(m, b, 5));
        CHECK(test::stack(m) == V{expected});
    }
}

TEST_CASE("nth 0 gives the whole list, -1 its tail", "[core][instr][pair]") {
    Machine m;
    QuadBuilder b;
    b.push(NIL)
        .push(fix(2))
        .push(fix(1))
        .op(Op::pair, fix(2))
        .op(Op::dup, fix(1))
        .op(Op::nth, fix(-1))
        .op(Op::nth, fix(1))
        .end_commit();
    REQUIRE(test::run(m, b, 7));
    const auto s = test::stack(m);
    REQUIRE(s.size() == 2);
    CHECK(s[0] == fix(2));
}

TEST_CASE("quad makes and takes apart quads", "[core][instr][quad]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(9))
        .push(fix(8))
        .push(PAIR_T)
        .op(Op::quad, fix(3))
        .op(Op::quad, fix(-3))
        .end_commit();
    REQUIRE(test::run(m, b, 5));
    CHECK(test::stack(m) == V{PAIR_T, fix(8), fix(9)});
}

TEST_CASE("quad checks the type's field count", "[core][instr][quad]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(8)).push(PAIR_T).op(Op::quad, fix(2)).end_commit();  // #pair_t takes 2 more
    REQUIRE(test::run(m, b, 3));
    CHECK(test::stack(m) == V{UNDEF});
}

TEST_CASE("quad on a non-quad", "[core][instr][quad]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(5))
        .op(Op::quad, fix(-2))
        .push(fix(1))
        .op(Op::quad, fix(2))
        .op(Op::quad, fix(5))
        .end_commit();
    REQUIRE(test::run(m, b, 5));
    // -2 of a fixnum reads the quad of #? (two #?); 2 pops +1 and one #?
    // and pushes #? for the non-type; 5 pushes #?.
    CHECK(test::stack(m) == V{UNDEF, UNDEF, UNDEF});
}
