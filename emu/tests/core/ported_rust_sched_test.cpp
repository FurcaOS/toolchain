// Ports of the scheduler, sponsor and collector unit tests of uFork vm/rs
// (commit 9401339); see RUST_TESTS.md.
#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

struct Harness {
    Machine m;
    std::vector<Error> audit_err;

    explicit Harness(const Config& c = Config{}) : m{c} {
        m.set_audit_fn([this](const Audit& a) { audit_err.push_back(a.error); });
    }
    void boot(Word beh, Word msg = UNDEF) { test::send(m, test::make_actor(m, beh), msg); }
};

template <typename Q>
Word q(Q qualifier) {
    return fix(static_cast<Num>(qualifier));
}

// core.rs load_fib_test: fib(6) sends 8 to a customer that asserts it.
QuadBuilder fib_test() {
    QuadBuilder b;
    b.label("commit").end_commit();
    b.label("send_msg").op_to(Op::actor, q(ActorOp::send), "commit");
    b.label("cust_send").op_to(Op::msg, fix(1), "send_msg");

    b.label("fib").op(Op::msg, fix(-1));                          // n
    b.op(Op::dup, fix(1)).push(fix(2)).op(Op::cmp, CmpOp::lt);    // n n<2
    b.op_to(Op::if_, "cust_send", "fib_5");                       // n
    b.label("fib_5").op(Op::msg, fix(1)).push("fib_k");           // n cust fib-k
    b.op(Op::actor, ActorOp::create);                             // n k=fib-k.cust
    b.op(Op::pick, fix(2)).push(fix(1)).op(Op::alu, AluOp::sub);  // n k n-1
    b.op(Op::pick, fix(2)).op(Op::pair, fix(1));                  // n k k,n-1
    b.push(UNDEF).push("fib").op(Op::actor, ActorOp::create);     // n k k,n-1 fib.#?
    b.op(Op::actor, ActorOp::send);                               // n k
    b.op(Op::roll, fix(2)).push(fix(2)).op(Op::alu, AluOp::sub);  // k n-2
    b.op(Op::roll, fix(2)).op(Op::pair, fix(1));                  // k,n-2
    b.push(UNDEF).push("fib");                                    // k,n-2 #? fib-beh
    b.op_to(Op::actor, q(ActorOp::create), "send_msg");           // k,n-2 fib.#?

    b.label("fib_k");                                                  // state: cust
    b.op(Op::msg, fix(0)).op(Op::state, fix(0)).op(Op::pair, fix(1));  // cust,m
    b.push("fib_k2").op_to(Op::actor, q(ActorOp::become), "commit");

    b.label("fib_k2");                                                     // state: cust,m
    b.op(Op::state, fix(-1)).op(Op::msg, fix(0)).op(Op::alu, AluOp::add);  // m+n
    b.op_to(Op::state, fix(1), "send_msg");                                // m+n cust

    b.label("test").push(fix(6)).push(UNDEF).push("eq_8");
    b.op(Op::actor, ActorOp::create).op(Op::pair, fix(1));  // cust,6
    b.push(UNDEF).push("fib").op_to(Op::actor, q(ActorOp::create), "send_msg");

    b.label("eq_8").op(Op::msg, fix(0)).op_to(Op::assert_, fix(8), "commit");
    return b;
}

}  // namespace

TEST_CASE("rust: run_loop_terminates", "[core][rust]") {
    Harness h;
    QuadBuilder b;
    b.label("sink").end_commit();
    b.load(h.m);
    h.boot(b.at("sink"));
    CHECK(h.m.run_loop(0) == fix(E_OK));
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: run_loop_aborts", "[core][rust]") {
    Harness h;
    QuadBuilder b;
    b.label("abort").push(UNDEF).end_abort();
    b.load(h.m);
    h.boot(b.at("abort"));
    CHECK(h.m.run_loop(0) == fix(E_OK));
    CHECK(h.audit_err == std::vector<Error>{E_ABORT});
}

TEST_CASE("rust: gc_before_and_after_run", "[core][rust]") {
    Harness h;
    const QuadBuilder b = fib_test();
    b.load(h.m);
    h.boot(b.at("test"));
    // core.rs collects here; the collector call is added with the collector.
    CHECK(h.m.run_loop(1024) == fix(E_OK));
    CHECK(h.audit_err.empty());
}

TEST_CASE("rust: fib asserts the wrong value", "[core][rust]") {
    // Not in core.rs: checks that eq_8 really asserts, by running fib(5) = 5.
    Harness h;
    QuadBuilder b = fib_test();
    b.load(h.m);
    const Word five = Word::rom(b.at("test").ofs());
    const std::vector<Quad> push5{Quad{INSTR_T, q(Op::push), fix(5), Word::rom(five.ofs() + 1)}};
    REQUIRE(h.m.rom_write(five.ofs(), push5) == E_OK);
    h.boot(b.at("test"));
    CHECK(h.m.run_loop(1024) == fix(E_OK));
    CHECK(h.audit_err == std::vector<Error>{E_ASSERT});
}

TEST_CASE("rust: recover_from_resource_exhaustion (width)", "[core][rust]") {
    // core.rs builds the signals as raw 32-bit words; on 64 bits they are
    // the fixnums of the errors. core.rs never refills the root sponsor.
    Config c;
    c.refill = Refill::never;
    Harness h{c};
    const QuadBuilder b = fib_test();
    b.load(h.m);
    h.boot(b.at("test"));
    h.m.set_sponsor_memory(SPONSOR, fix(3));
    h.m.set_sponsor_events(SPONSOR, fix(1));
    h.m.set_sponsor_cycles(SPONSOR, fix(8));
    CHECK(h.m.run_loop(256) == fix(E_MEM_LIM));
    h.m.set_sponsor_memory(SPONSOR, fix(8));
    h.m.set_sponsor_events(SPONSOR, fix(1));
    h.m.set_sponsor_cycles(SPONSOR, fix(2));
    CHECK(h.m.run_loop(256) == fix(E_CPU_LIM));
    h.m.set_sponsor_memory(SPONSOR, fix(8));
    h.m.set_sponsor_cycles(SPONSOR, fix(8));
    CHECK(h.m.run_loop(256) == fix(E_MSG_LIM));
    CHECK(h.audit_err.empty());
}
