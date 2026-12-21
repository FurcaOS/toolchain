#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;
using V = std::vector<Word>;

namespace {

// Builds {1: 10, 2: 20} (2 first), then appends `tail` and ends.
V with_dict(const std::function<void(QuadBuilder&)>& tail, int steps) {
    Machine m;
    QuadBuilder b;
    b.push(NIL).push(fix(1)).push(fix(10)).op(Op::dict, DictOp::add);
    b.push(fix(2)).push(fix(20)).op(Op::dict, DictOp::add);
    tail(b);
    b.end_commit();
    REQUIRE(test::run(m, b, 7 + steps));
    V out = test::stack(m);
    // Replace a dict on top by its entries, key and value, first entry first.
    if (!out.empty() && m.typeq(DICT_T, out[0])) {
        V entries;
        for (Word d = out[0]; m.typeq(DICT_T, d); d = m.z(d)) {
            entries.push_back(m.x(d));
            entries.push_back(m.y(d));
        }
        return entries;
    }
    return out;
}

}  // namespace

TEST_CASE("dict add puts the entry first", "[core][instr][dict]") {
    CHECK(with_dict([](QuadBuilder&) {}, 0) == V{fix(2), fix(20), fix(1), fix(10)});
}

TEST_CASE("dict has", "[core][instr][dict]") {
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(1)).op(Op::dict, DictOp::has); }, 2) ==
          V{TRUE});
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(3)).op(Op::dict, DictOp::has); }, 2) ==
          V{FALSE});
}

TEST_CASE("dict get, and a missing key", "[core][instr][dict]") {
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(1)).op(Op::dict, DictOp::get); }, 2) ==
          V{fix(10)});
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(3)).op(Op::dict, DictOp::get); }, 2) ==
          V{UNDEF});
}

TEST_CASE("dict set replaces or adds", "[core][instr][dict]") {
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(1)).push(fix(11)).op(Op::dict, DictOp::set); },
                    3) == V{fix(1), fix(11), fix(2), fix(20)});
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(3)).push(fix(30)).op(Op::dict, DictOp::set); },
                    3) == V{fix(3), fix(30), fix(2), fix(20), fix(1), fix(10)});
}

TEST_CASE("dict del keeps the order of the other entries", "[core][instr][dict]") {
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(1)).op(Op::dict, DictOp::del); }, 2) ==
          V{fix(2), fix(20)});
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(2)).op(Op::dict, DictOp::del); }, 2) ==
          V{fix(1), fix(10)});
    CHECK(with_dict([](QuadBuilder& b) { b.push(fix(3)).op(Op::dict, DictOp::del); }, 2) ==
          V{fix(2), fix(20), fix(1), fix(10)});
}

TEST_CASE("an unknown dict qualifier is out of bounds", "[core][instr][dict]") {
    Machine m;
    QuadBuilder b;
    b.op(Op::dict, fix(5)).end_commit();
    const auto r = test::run(m, b, 1);
    REQUIRE_FALSE(r);
    CHECK(r.error() == E_BOUNDS);
}
