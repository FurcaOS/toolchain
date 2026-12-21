#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/core/clock.hpp"
#include "ufork/devices/clock.hpp"
#include "ufork/devices/keys.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

using test::Recorder;
constexpr std::int64_t RECORDER = test::RECORDER_KEY;

// Reads the clock twice, with the recorder as the customer; returns the
// two answers.
std::vector<Word> read_twice(Machine& m) {
    m.install_device(devices::CLOCK_KEY, std::make_unique<devices::ClockDevice>());
    auto rec = std::make_unique<Recorder>();
    Recorder& r = *rec;
    m.install_device(RECORDER, std::move(rec));
    QuadBuilder b{40};
    b.label("beh");
    for (int i = 0; i < 2; ++i) {
        b.push(device_cap(RECORDER)).push(device_cap(devices::CLOCK_KEY));
        b.op(Op::actor, ActorOp::send);
    }
    b.op(Op::push, fix(0)).op(Op::drop, fix(1)).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("beh")), NIL);
    REQUIRE(m.run_loop(0) == fix(E_OK));
    return r.received;
}

}  // namespace

TEST_CASE("the real clock never goes back", "[devices][clock]") {
    RealClock c;
    std::uint64_t last = c.now_us();
    for (int i = 0; i < 1000; ++i) {
        const std::uint64_t now = c.now_us();
        CHECK(now >= last);
        last = now;
    }
    c.wait_until(last + 2000);
    CHECK(c.now_us() >= last + 2000);
}

TEST_CASE("the virtual clock counts instructions and jumps forward", "[devices][clock]") {
    Machine m;
    VirtualClock c{m};
    CHECK(c.now_us() == 0);
    QuadBuilder b;
    b.push(fix(1)).push(fix(2)).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, Word::rom(ROM_BASE_OFS)), NIL);
    REQUIRE(m.run_loop(0) == fix(E_OK));
    CHECK(m.instructions() == 3);
    CHECK(c.now_us() == 3);
    c.wait_until(1000);
    CHECK(c.now_us() == 1000);
    c.wait_until(10);  // in the past: no change
    CHECK(c.now_us() == 1000);
}

TEST_CASE("the clock device answers monotonic fixnums", "[devices][clock]") {
    SECTION("real clock") {
        Machine m;
        const auto v = read_twice(m);
        REQUIRE(v.size() == 2);
        REQUIRE(v[0].is_fix());
        REQUIRE(v[1].is_fix());
        CHECK(v[1].fix() >= v[0].fix());
    }
    SECTION("virtual clock") {
        Machine m;
        m.set_clock(std::make_unique<VirtualClock>(m));
        const auto v = read_twice(m);
        REQUIRE(v.size() == 2);
        CHECK(v[0].fix() == 9);  // after the 9 instructions of the sender
        CHECK(v[1].fix() >= v[0].fix());
    }
}

TEST_CASE("a clock request without a customer capability is refused", "[devices][clock]") {
    Machine m;
    m.install_device(devices::CLOCK_KEY, std::make_unique<devices::ClockDevice>());
    std::vector<Audit> audits;
    m.set_audit_fn([&](const Audit& a) { audits.push_back(a); });
    test::send(m, device_cap(devices::CLOCK_KEY), fix(5));
    CHECK(m.run_loop(0) == fix(E_OK));
    REQUIRE(audits.size() == 1);
    CHECK(audits[0].error == E_NOT_CAP);
}

TEST_CASE("a deterministic machine has the virtual clock", "[devices][clock]") {
    Machine m{Config{.deterministic = true}};
    CHECK(m.clock().now_us() == 0);
    m.clock().wait_until(123);
    CHECK(m.clock().now_us() == 123);
}
