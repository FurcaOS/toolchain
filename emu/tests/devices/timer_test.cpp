#include <catch2/catch_test_macros.hpp>

#include <chrono>

#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/core/clock.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/devices/timer.hpp"

using namespace ufork;
using test::QuadBuilder;
using test::Recorder;

namespace {

struct Rig {
    Machine m;
    devices::TimerDevice* timer = nullptr;
    Recorder* rec = nullptr;
    Word timer_cap = device_cap(devices::TIMER_KEY);
    Word rec_cap = device_cap(test::RECORDER_KEY);

    explicit Rig(bool virtual_clock) {
        auto t = std::make_unique<devices::TimerDevice>();
        timer = t.get();
        m.install_device(devices::TIMER_KEY, std::move(t));
        auto r = std::make_unique<Recorder>();
        rec = r.get();
        m.install_device(test::RECORDER_KEY, std::move(r));
        if (virtual_clock) m.set_clock(std::make_unique<VirtualClock>(m));
    }
};

}  // namespace

TEST_CASE("a delayed message arrives after its delay", "[devices][timer]") {
    Rig r{false};
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(50), r.rec_cap}, fix(7)));
    const auto t0 = std::chrono::steady_clock::now();
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    const auto elapsed = std::chrono::steady_clock::now() - t0;
    CHECK(elapsed >= std::chrono::milliseconds(50));
    CHECK(r.m.last_stop() == Stop::idle);
    CHECK(r.rec->received == std::vector<Word>{fix(7)});
}

TEST_CASE("the virtual clock jumps to the deadline", "[devices][timer]") {
    Rig r{true};
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(50), r.rec_cap}, fix(7)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.m.clock().now_us() == 50'000);
    CHECK(r.rec->received == std::vector<Word>{fix(7)});
}

TEST_CASE("timers fire in deadline order", "[devices][timer]") {
    Rig r{true};
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(30), r.rec_cap}, fix(3)));
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(10), r.rec_cap}, fix(1)));
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(10), r.rec_cap}, fix(2)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.rec->received == std::vector<Word>{fix(1), fix(2), fix(3)});
}

TEST_CASE("a requestor timer sends its result to the callback", "[devices][timer]") {
    Rig r{true};
    test::send(r.m, r.timer_cap, test::list(r.m, {UNDEF, r.rec_cap, fix(5)}, fix(42)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.rec->received == std::vector<Word>{fix(42)});
}

TEST_CASE("a cancelled timer never fires", "[devices][timer]") {
    Rig r{true};
    QuadBuilder b;  // the canceller: sends #? to the cancel capability it gets
    b.push(UNDEF).op(Op::msg, fix(0)).op(Op::actor, ActorOp::send).end_commit();
    b.load(r.m);
    const Word canceller = test::make_actor(r.m, Word::rom(ROM_BASE_OFS));
    test::send(r.m, r.timer_cap, test::list(r.m, {canceller, r.rec_cap, fix(50)}, fix(42)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.m.last_stop() == Stop::idle);
    CHECK(r.rec->received.empty());
    CHECK(r.timer->active() == 0);
    CHECK(r.m.clock().now_us() < 50'000);  // the run did not wait for it
}

TEST_CASE("a pending timer event survives a collection", "[devices][timer]") {
    Rig r{true};
    const Word msg = test::list(r.m, {fix(1), fix(2)});
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(10), r.rec_cap}, msg));
    (void)r.m.run_loop(1);  // handles the request only
    REQUIRE(r.timer->active() == 1);
    r.m.gc_collect();
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    REQUIRE(r.rec->received.size() == 1);
    CHECK(format_value(r.m, r.rec->received[0]) == "(+1 +2)");
}

TEST_CASE("a timer fires while the machine is busy", "[devices][timer]") {
    Rig r{true};
    QuadBuilder b;  // loops forever
    b.label("loop").op_to(Op::push, fix(0), "drop").label("drop").op_to(Op::drop, fix(1), "loop");
    b.load(r.m);
    test::send(r.m, test::make_actor(r.m, Word::rom(ROM_BASE_OFS)), NIL);
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(0), r.rec_cap}, fix(9)));
    CHECK(r.m.run_loop(2000) == UNDEF);
    CHECK(r.m.last_stop() == Stop::limit);
    CHECK(r.rec->received == std::vector<Word>{fix(9)});
}

TEST_CASE("malformed timer requests are refused", "[devices][timer]") {
    Rig r{true};
    std::vector<Error> errors;
    r.m.set_audit_fn([&](const Audit& a) { errors.push_back(a.error); });
    test::send(r.m, r.timer_cap, test::list(r.m, {fix(10), fix(3)}, fix(7)));
    test::send(r.m, r.timer_cap, test::list(r.m, {UNDEF, r.rec_cap, TRUE}, fix(7)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    CHECK(errors == std::vector<Error>{E_NOT_CAP, E_NOT_FIX});
    CHECK(r.timer->active() == 0);
}
