#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

TEST_CASE("push and debug", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(1)).op(Op::debug).push(NIL).end_commit();
    REQUIRE(test::run(m, b, 3));
    CHECK(test::stack(m) == V{NIL, fix(1)});
}

TEST_CASE("push follows resolved forward references", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push("fwd").end_commit().label("fwd").quad(FWD_REF_T, UNDEF, UNDEF, TRUE);
    REQUIRE(test::run(m, b, 1));
    CHECK(test::stack(m) == V{TRUE});
}

TEST_CASE("push of an unresolved forward reference fails", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push("fwd").end_commit().label("fwd").quad(FWD_REF_T, UNDEF, UNDEF, UNDEF);
    const auto r = test::run(m, b, 1);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_NOT_PTR);
}

TEST_CASE("if branches on truthiness", "[core][instr]") {
    for (const auto& [cond, taken] : std::vector<std::pair<Word, bool>>{{TRUE, true},
                                                                        {fix(1), true},
                                                                        {FALSE, false},
                                                                        {UNDEF, false},
                                                                        {NIL, false},
                                                                        {fix(0), false}}) {
        Machine m;
        QuadBuilder b;
        b.push(cond).op_to(Op::if_, "yes", "no").label("yes").end_commit().label("no").end_abort();
        REQUIRE(test::run(m, b, 2));
        CHECK(m.ip() == (taken ? b.at("yes") : b.at("no")));
    }
}

TEST_CASE("jump continues at a popped instruction", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push("there").op(Op::jump).end_abort().label("there").end_commit();
    REQUIRE(test::run(m, b, 2));
    CHECK(m.ip() == b.at("there"));
}

TEST_CASE("jump to a non-instruction fails", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(3)).op(Op::jump).end_commit();
    const auto r = test::run(m, b, 2);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_NOT_EXE);
}

TEST_CASE("typeq on each word type", "[core][instr]") {
    const Word actor = Word::ram(RAM_BASE_OFS);  // the first quad reserved below
    const Word cap = Machine::ptr_to_cap(actor);
    struct Case {
        Word type;
        Word value;
        bool expected;
    };
    for (const Case& c : std::vector<Case>{
             {FIXNUM_T, fix(-5), true},
             {FIXNUM_T, NIL, false},
             {ACTOR_T, cap, true},
             {ACTOR_T, actor, false},  // a RAM pointer is not an actor capability
             {PROXY_T, cap, true},
             {PAIR_T, NIL, false},
             {TYPE_T, PAIR_T, true},
             {TYPE_T, fix(1), false},
             {INSTR_T, Word::rom(16), true},
             {PAIR_T, Word::rom(16), false},
             {PAIR_T, Word{0x1000'0000'0000'0000}, false},  // a never-made pattern
         }) {
        Machine mm;
        QuadBuilder b;
        b.push(c.value).op_to(Op::typeq, c.type, Word::rom(18)).end_commit();
        if (c.value == cap || c.value == actor) {
            (void)mm.reserve(Quad{ACTOR_T, Word::rom(16), NIL, UNDEF});
        }
        REQUIRE(test::run(mm, b, 2));
        CHECK(test::stack(mm) == V{c.expected ? TRUE : FALSE});
    }
}

TEST_CASE("typeq needs a type", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(1)).op_to(Op::typeq, fix(1), Word::rom(18)).end_commit();
    const auto r = test::run(m, b, 2);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_NO_TYPE);
}

TEST_CASE("eq compares with the immediate", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(2))
        .op_to(Op::eq, fix(2), Word::rom(18))
        .push(NIL)
        .op_to(Op::eq, fix(2), Word::rom(20))
        .end_commit();
    REQUIRE(test::run(m, b, 4));
    CHECK(test::stack(m) == V{FALSE, TRUE});
}

TEST_CASE("assert passes on equal and fails otherwise", "[core][instr]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(2))
        .op_to(Op::assert_, fix(2), Word::rom(18))
        .push(fix(3))
        .op_to(Op::assert_, fix(2), Word::rom(20))
        .end_commit();
    const auto r = test::run(m, b, 4);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_ASSERT);
    CHECK(m.ip() == Word::rom(19));
}
