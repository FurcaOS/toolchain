#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

// Pushes +1 +2 +3 (so +3 is on top), then runs `op imm`.
V after(Op op, Num imm, int pushes = 3) {
    Machine m;
    QuadBuilder b;
    for (int i = 1; i <= pushes; ++i)
        b.push(fix(i));
    b.op(op, fix(imm)).end_commit();
    REQUIRE(test::run(m, b, pushes + 1));
    return test::stack(m);
}

}  // namespace

TEST_CASE("pick copies an item", "[core][instr][stack]") {
    CHECK(after(Op::pick, 1) == V{fix(3), fix(3), fix(2), fix(1)});
    CHECK(after(Op::pick, 3) == V{fix(1), fix(3), fix(2), fix(1)});
    CHECK(after(Op::pick, 0) == V{UNDEF, fix(3), fix(2), fix(1)});
    CHECK(after(Op::pick, 4) == V{UNDEF, fix(3), fix(2), fix(1)});  // underflow
    // A negative pick copies the top item to depth -n (core.rs).
    CHECK(after(Op::pick, -2) == V{fix(3), fix(2), fix(3), fix(1)});
}

TEST_CASE("roll moves an item", "[core][instr][stack]") {
    CHECK(after(Op::roll, 3) == V{fix(1), fix(3), fix(2)});
    CHECK(after(Op::roll, -3) == V{fix(2), fix(1), fix(3)});
    CHECK(after(Op::roll, 1) == V{fix(3), fix(2), fix(1)});
    CHECK(after(Op::roll, 4) == V{UNDEF, fix(3), fix(2), fix(1)});  // out of range
    CHECK(after(Op::roll, -4) == V{fix(2), fix(1)});                // out of range
}

TEST_CASE("dup copies the top items", "[core][instr][stack]") {
    CHECK(after(Op::dup, 2) == V{fix(3), fix(2), fix(3), fix(2), fix(1)});
    CHECK(after(Op::dup, 0) == V{fix(3), fix(2), fix(1)});
    CHECK(after(Op::dup, 2, 1) == V{fix(1), UNDEF, fix(1)});  // underflow
}

TEST_CASE("drop removes items, underflow gives no error", "[core][instr][stack]") {
    CHECK(after(Op::drop, 2) == V{fix(1)});
    CHECK(after(Op::drop, 5) == V{});
    CHECK(after(Op::drop, -1) == V{fix(3), fix(2), fix(1)});
}

TEST_CASE("drop 1 on an empty stack, then push +1", "[core][instr][stack]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::drop, fix(1)).push(fix(1)).end_commit();
    REQUIRE(test::run(m, b, 2));
    CHECK(test::stack(m) == V{fix(1)});
}

TEST_CASE("index operands must be fixnums from -32 to 31", "[core][instr][stack]") {
    for (const auto& [imm, err] : std::vector<std::pair<Word, Error>>{
             {fix(32), E_BOUNDS}, {fix(-33), E_BOUNDS}, {NIL, E_NOT_FIX}}) {
        Machine m;
        QuadBuilder b;
        b.op_to(Op::pick, imm, Word::rom(17)).end_commit();
        const auto r = test::run(m, b, 1);
        REQUIRE_FALSE(r);
        CHECK(r.error() == err);
    }
}
