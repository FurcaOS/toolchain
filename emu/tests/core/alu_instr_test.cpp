#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

constexpr Num MAX = (Num{1} << 62) - 1;
constexpr Num MIN = -(Num{1} << 62);

// Pushes `a` and `b`, then runs `op q`; returns the stack, top first.
template <typename Q>
V binary(Op op, Q q, Word a, Word b) {
    Machine m;
    QuadBuilder qb;
    qb.push(a).push(b).op(op, q).end_commit();
    REQUIRE(test::run(m, qb, 3));
    return test::stack(m);
}

V alu(AluOp q, Num a, Num b) {
    return binary(Op::alu, q, fix(a), fix(b));
}

}  // namespace

TEST_CASE("alu bitwise and arithmetic", "[core][instr][alu]") {
    CHECK(alu(AluOp::and_, 0b1100, 0b1010) == V{fix(0b1000)});
    CHECK(alu(AluOp::or_, 0b1100, 0b1010) == V{fix(0b1110)});
    CHECK(alu(AluOp::xor_, 0b1100, 0b1010) == V{fix(0b0110)});
    CHECK(alu(AluOp::add, 2, 3) == V{fix(5)});
    CHECK(alu(AluOp::sub, 2, 3) == V{fix(-1)});
    CHECK(alu(AluOp::mul, -4, 3) == V{fix(-12)});
}

TEST_CASE("alu not", "[core][instr][alu]") {
    Machine m;
    QuadBuilder b;
    b.push(fix(5)).op(Op::alu, AluOp::not_).push(NIL).op(Op::alu, AluOp::not_).end_commit();
    REQUIRE(test::run(m, b, 4));
    CHECK(test::stack(m) == V{UNDEF, fix(-6)});
}

TEST_CASE("overflow wraps", "[core][instr][alu]") {
    CHECK(alu(AluOp::add, MAX, 1) == V{fix(MIN)});
    CHECK(alu(AluOp::sub, MIN, 1) == V{fix(MAX)});
    CHECK(alu(AluOp::mul, MAX, 2) == V{fix(-2)});
}

TEST_CASE("Euclidean division leaves the quotient on top", "[core][instr][alu]") {
    CHECK(alu(AluOp::div, -7, 2) == V{fix(-4), fix(1)});
    CHECK(alu(AluOp::div, 7, -2) == V{fix(-3), fix(1)});
    CHECK(alu(AluOp::div, -17, 5) == V{fix(-4), fix(3)});
}

TEST_CASE("division by zero", "[core][instr][alu]") {
    CHECK(alu(AluOp::div, 5, 0) == V{UNDEF, UNDEF});
    CHECK(binary(Op::alu, AluOp::div, NIL, fix(2)) == V{UNDEF, UNDEF});
}

TEST_CASE("long shifts", "[core][instr][alu]") {
    CHECK(alu(AluOp::lsl, 1, 63) == V{fix(0)});
    CHECK(alu(AluOp::asr, -1, Num{1} << 40) == V{fix(-1)});
    CHECK(alu(AluOp::lsr, -1, 1) == V{fix(MAX)});
    CHECK(alu(AluOp::asr, -8, 1) == V{fix(-4)});
}

TEST_CASE("rotation through bit 62", "[core][instr][alu]") {
    CHECK(alu(AluOp::ror, 1, 1) == V{fix(MIN)});
    CHECK(alu(AluOp::rol, 1, 64) == V{fix(2)});
}

TEST_CASE("operand of the wrong type", "[core][instr][alu]") {
    CHECK(binary(Op::alu, AluOp::add, NIL, fix(1)) == V{UNDEF});
    CHECK(binary(Op::alu, AluOp::add, fix(1), NIL) == V{UNDEF});
    CHECK(alu(static_cast<AluOp>(13), 1, 2) == V{UNDEF});  // unknown qualifier
}

TEST_CASE("cmp", "[core][instr][cmp]") {
    CHECK(binary(Op::cmp, CmpOp::eq, NIL, NIL) == V{TRUE});
    CHECK(binary(Op::cmp, CmpOp::ne, NIL, fix(0)) == V{TRUE});
    CHECK(binary(Op::cmp, CmpOp::lt, fix(MIN), fix(MAX)) == V{TRUE});
    CHECK(binary(Op::cmp, CmpOp::le, fix(3), fix(3)) == V{TRUE});
    CHECK(binary(Op::cmp, CmpOp::gt, fix(-1), fix(0)) == V{FALSE});
    CHECK(binary(Op::cmp, CmpOp::ge, fix(0), fix(-1)) == V{TRUE});
    CHECK(binary(Op::cmp, CmpOp::lt, NIL, fix(1)) == V{UNDEF});
    CHECK(binary(Op::cmp, static_cast<CmpOp>(9), fix(1), fix(1)) == V{UNDEF});
}
