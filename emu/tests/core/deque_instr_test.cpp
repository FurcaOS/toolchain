#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

V run(const std::function<void(QuadBuilder&)>& code, int steps) {
    Machine m;
    QuadBuilder b;
    code(b);
    b.end_commit();
    REQUIRE(test::run(m, b, steps));
    return test::stack(m);
}

QuadBuilder& dq(QuadBuilder& b, DequeOp q) {
    return b.op(Op::deque, q);
}

}  // namespace

TEST_CASE("deque new is empty", "[core][instr][deque]") {
    CHECK(run([](QuadBuilder& b) { dq(dq(b, DequeOp::new_), DequeOp::empty); }, 2) == V{TRUE});
    CHECK(run([](QuadBuilder& b) { dq(dq(b, DequeOp::new_), DequeOp::len); }, 2) == V{fix(0)});
    CHECK(run([](QuadBuilder& b) { dq(b.push(NIL), DequeOp::empty); }, 2) == V{TRUE});
}

TEST_CASE("push then pop takes from the front", "[core][instr][deque]") {
    CHECK(run(
              [](QuadBuilder& b) {
                  dq(b, DequeOp::new_);
                  dq(b.push(fix(1)), DequeOp::push);
                  dq(b.push(fix(2)), DequeOp::push);
                  dq(b, DequeOp::pop);
              },
              6)[0] == fix(2));
}

TEST_CASE("put then pop moves the back to the front", "[core][instr][deque]") {
    const V s = run(
        [](QuadBuilder& b) {
            dq(b, DequeOp::new_);
            dq(b.push(fix(1)), DequeOp::put);
            dq(b.push(fix(2)), DequeOp::put);
            dq(b, DequeOp::pop);
            b.op(Op::roll, fix(2));
            dq(b, DequeOp::len);
        },
        8);
    CHECK(s == V{fix(1), fix(1)});  // length 1 on top, the item 1 below
}

TEST_CASE("push then pull takes from the back", "[core][instr][deque]") {
    CHECK(run(
              [](QuadBuilder& b) {
                  dq(b, DequeOp::new_);
                  dq(b.push(fix(1)), DequeOp::push);
                  dq(b.push(fix(2)), DequeOp::push);
                  dq(b, DequeOp::pull);
              },
              6)[0] == fix(1));
}

TEST_CASE("len counts both ends", "[core][instr][deque]") {
    CHECK(run(
              [](QuadBuilder& b) {
                  dq(b, DequeOp::new_);
                  dq(b.push(fix(1)), DequeOp::push);
                  dq(b.push(fix(2)), DequeOp::put);
                  dq(b.push(fix(3)), DequeOp::put);
                  dq(b, DequeOp::len);
              },
              8) == V{fix(3)});
}

TEST_CASE("pop and pull on an empty deque give #?", "[core][instr][deque]") {
    CHECK(run([](QuadBuilder& b) { dq(dq(b, DequeOp::new_), DequeOp::pop); }, 2) ==
          V{UNDEF, EMPTY_DQ});
    CHECK(run([](QuadBuilder& b) { dq(dq(b, DequeOp::new_), DequeOp::pull); }, 2) ==
          V{UNDEF, EMPTY_DQ});
    CHECK(run([](QuadBuilder& b) { dq(b.push(fix(3)), DequeOp::pop); }, 2) == V{UNDEF, fix(3)});
}

TEST_CASE("an unknown deque qualifier is out of bounds", "[core][instr][deque]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::deque, fix(7)).end_commit();
    const auto r = test::run(m, b, 1);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_BOUNDS);
}
