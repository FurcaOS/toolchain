// Ports of the instruction-level unit tests of uFork vm/rs (commit 9401339);
// see RUST_TESTS.md.
#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

// A machine whose audit function records errors, as core.rs's audit_err.
struct Harness {
    Machine m;
    std::vector<Error> audit_err;

    explicit Harness(const Config& c = Config{}) : m{c} {
        m.set_audit_fn([this](const Audit& a) { audit_err.push_back(a.error); });
    }
    // An actor with `beh` and an event to it from the root sponsor.
    Word boot(Word beh, Word msg = UNDEF) {
        const Word a = test::make_actor(m, beh);
        test::send(m, a, msg);
        return a;
    }
};

}  // namespace

TEST_CASE("rust: fix values roundtrip", "[core][rust]") {
    for (const Num n : {Num{0}, Num{42}, Num{-42}}) {
        const Word w = fix(n);
        const Word v = Word::from_raw(w.raw);
        CHECK(v.is_fix());
        CHECK(fix(v.fix()) == w);
        CHECK(v.fix() == n);
    }
}

TEST_CASE("rust: ptr_is_distinct_from_cap", "[core][rust]") {
    const Word p = Word::ram(42);
    const Word c = Word::cap(42);
    CHECK(p.raw != c.raw);
    CHECK(p.ofs() == c.ofs());
}

TEST_CASE("rust: base types are 64 bits (width)", "[core][rust]") {
    CHECK(sizeof(Error) == 4);
    CHECK(sizeof(Raw) == 8);
    CHECK(sizeof(Num) == 8);
    CHECK(sizeof(Word) == 8);
    CHECK(sizeof(Quad) == 32);
}

TEST_CASE("rust: core_initialization", "[core][rust]") {
    Harness h;
    CHECK(h.m.free_count() == 0);
    CHECK(h.m.get(MEMORY)[X] == NIL);  // ram_next
    CHECK(h.m.e_first() == NIL);
    CHECK(h.m.k_first() == NIL);
    CHECK(h.m.kp() == NIL);
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: basic_memory_allocation", "[core][rust]") {
    Harness h;
    const Raw top_before = h.m.ram_top();
    const auto m1 = h.m.reserve(Quad{PAIR_T, fix(1), fix(1), UNDEF});
    REQUIRE(m1);
    CHECK(m1->is_ptr());
    const Word m2 = h.m.reserve(Quad{PAIR_T, fix(2), fix(2), UNDEF}).value();
    const Word m3 = h.m.reserve(Quad{PAIR_T, fix(3), fix(3), UNDEF}).value();
    h.m.release(m2);
    h.m.release(m3);
    REQUIRE(h.m.reserve(Quad{PAIR_T, fix(4), fix(4), UNDEF}));
    CHECK(h.m.ram_top() - top_before == 3);
    CHECK(h.m.free_count() == 1);
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: dict_operations", "[core][rust]") {
    Harness h;
    QuadBuilder b;
    const auto dict = [&](DictOp q) -> QuadBuilder& { return b.op(Op::dict, q); };
    const auto assert_ = [&](Word v) -> QuadBuilder& { return b.op(Op::assert_, v); };
    dict(DictOp::has);
    assert_(FALSE);
    b.push(NIL).push(fix(0)).op(Op::dup, fix(2));
    dict(DictOp::has);
    assert_(FALSE);
    dict(DictOp::get);
    assert_(UNDEF);
    b.push(NIL).push(fix(0)).push(TRUE);
    dict(DictOp::set);
    b.op(Op::pick, fix(1)).push(fix(0));
    dict(DictOp::get);
    assert_(TRUE);
    b.push(fix(1)).push(fix(-1));
    dict(DictOp::add);
    b.op(Op::pick, fix(1)).push(fix(0));
    dict(DictOp::get);
    assert_(TRUE);
    b.push(fix(0));
    dict(DictOp::del);
    b.op(Op::pick, fix(1)).push(fix(0));
    dict(DictOp::get);
    assert_(UNDEF);
    b.push(fix(1)).push(FALSE);
    dict(DictOp::add);
    b.op(Op::pick, fix(1)).push(fix(1)).push(TRUE);
    dict(DictOp::set);
    b.op(Op::pick, fix(1)).push(fix(1));
    dict(DictOp::del);
    b.op(Op::dup, fix(1)).push(fix(1));
    dict(DictOp::get);
    assert_(fix(-1));
    b.end_commit();
    b.load(h.m);
    h.boot(Word::rom(ROM_BASE_OFS));
    CHECK(h.m.run_loop(1024) == fix(E_OK));
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: deque_operations", "[core][rust]") {
    Harness h;
    QuadBuilder b;
    const auto dq = [&](DequeOp q) -> QuadBuilder& { return b.op(Op::deque, q); };
    const auto assert_ = [&](Word v) -> QuadBuilder& { return b.op(Op::assert_, v); };
    dq(DequeOp::empty);
    assert_(TRUE);
    dq(DequeOp::new_);
    b.op(Op::dup, fix(1));
    dq(DequeOp::empty);
    assert_(TRUE);
    for (int i = 1; i <= 3; ++i) {
        b.push(fix(i));
        dq(DequeOp::push);
    }
    b.op(Op::pick, fix(1));
    dq(DequeOp::empty);
    assert_(FALSE);
    b.op(Op::pick, fix(1));
    dq(DequeOp::len);
    assert_(fix(3));
    for (int i = 1; i <= 3; ++i) {
        dq(DequeOp::pull);
        assert_(fix(i));
    }
    dq(DequeOp::pull);
    assert_(UNDEF);
    b.op(Op::dup, fix(1));
    dq(DequeOp::len);
    assert_(fix(0));
    b.op(Op::dup, fix(1)).op(Op::msg, fix(0));
    dq(DequeOp::put);
    b.op(Op::msg, fix(-1));
    dq(DequeOp::put);
    b.op(Op::msg, fix(-2));
    dq(DequeOp::put);
    dq(DequeOp::pop);
    b.op(Op::roll, fix(-2));
    dq(DequeOp::pop);
    b.op(Op::roll, fix(-3));
    dq(DequeOp::pop);
    assert_(NIL);
    b.push(fix(1));
    dq(DequeOp::put);
    b.push(fix(2));
    dq(DequeOp::put);
    b.op(Op::dup, fix(1));
    dq(DequeOp::empty);
    assert_(FALSE);
    dq(DequeOp::pop);
    assert_(fix(1));
    b.push(fix(3));
    dq(DequeOp::put);
    b.op(Op::dup, fix(1));
    dq(DequeOp::len);
    assert_(fix(2));
    dq(DequeOp::pop);
    assert_(fix(2));
    dq(DequeOp::pop);
    assert_(fix(3));
    dq(DequeOp::pop);
    assert_(UNDEF);
    b.op(Op::dup, fix(1));
    dq(DequeOp::len);
    assert_(fix(0));
    b.end_commit();
    b.load(h.m);
    const Word beh = Word::rom(ROM_BASE_OFS);
    const Word a = test::make_actor(h.m, beh);
    test::send(h.m, a, test::list(h.m, {a, TRUE}));
    CHECK(h.m.run_loop(1024) == fix(E_OK));
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: instruction_smoke_test", "[core][rust]") {
    Config c;
    c.quota_memory = 16 * 1024;
    c.quota_events = 16 * 1024;
    c.quota_cycles = 16 * 1024;
    Harness h{c};
    QuadBuilder b;
    for (const Num n : {Num{0}, Num{1}, Num{5}, Num{-1}, Num{-3}}) {
        b.op(Op::dup, fix(n)).op(Op::drop, fix(n));
    }
    b.end_commit();
    b.load(h.m);
    h.boot(Word::rom(ROM_BASE_OFS));
    CHECK(h.m.run_loop(0) == fix(E_OK));
    CHECK(h.audit_err.empty());
}
