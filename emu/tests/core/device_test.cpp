#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

// Records the messages it receives; optionally answers each to a customer.
class StubDevice : public Device {
public:
    std::vector<Word> received;
    std::vector<Word> dropped;
    Word reply_to = UNDEF;
    Error fail = E_OK;
    int polls_left = 0;  // pending host work for this many polls
    Word held = UNDEF;

    Status handle_event(DeviceContext& ctx, const EventRef& e) override {
        if (fail != E_OK) return std::unexpected(fail);
        received.push_back(e.message);
        if (reply_to != UNDEF) return ctx.send(e.sponsor, reply_to, fix(99));
        return {};
    }
    void drop_proxy(DeviceContext&, Word proxy) override { dropped.push_back(proxy); }
    std::optional<Wakeup> pending() const override {
        return polls_left > 0 ? std::optional<Wakeup>{Wakeup{}} : std::nullopt;
    }
    void poll(DeviceContext& ctx) override {
        if (--polls_left == 0 && reply_to != UNDEF) (void)ctx.send(SPONSOR, reply_to, fix(7));
    }
    void roots(std::vector<Word>& out) const override {
        if (held != UNDEF) out.push_back(held);
        if (reply_to != UNDEF) out.push_back(reply_to);  // a customer it keeps
    }
};

constexpr std::int64_t KEY = 7;

StubDevice& install(Machine& m) {
    auto dev = std::make_unique<StubDevice>();
    StubDevice& ref = *dev;
    m.install_device(KEY, std::move(dev));
    return ref;
}

Config keep_all() {
    Config c;
    c.gc_free_divisor = 0;
    return c;
}

}  // namespace

TEST_CASE("a device receives a message without instructions running", "[core][device]") {
    Machine m;
    StubDevice& dev = install(m);
    const Word cycles = m.sponsor_cycles(SPONSOR);
    test::send(m, device_cap(KEY), fix(42));
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(dev.received == std::vector<Word>{fix(42)});
    CHECK(m.sponsor_cycles(SPONSOR) == cycles);  // no instruction ran
}

TEST_CASE("a program sends to a device that answers", "[core][device]") {
    Machine m{keep_all()};
    StubDevice& dev = install(m);
    QuadBuilder b;
    b.label("ask").push(fix(5)).push(device_cap(KEY)).op(Op::actor, ActorOp::send).end_commit();
    b.label("log").op(Op::msg, fix(0)).op(Op::state, fix(0)).op(Op::roll, fix(2));
    b.op(Op::pair, fix(1)).push("log").op(Op::actor, ActorOp::become).end_commit();
    b.load(m);
    const Word log = test::make_actor(m, b.at("log"));
    dev.reply_to = log;
    test::send(m, test::make_actor(m, b.at("ask")), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(dev.received == std::vector<Word>{fix(5)});
    CHECK(test::items(m, m.y(log)) == std::vector<Word>{fix(99)});
}

TEST_CASE("events to an uninstalled device are ignored", "[core][device]") {
    Machine m;
    test::send(m, device_cap(3), fix(1));
    CHECK(m.run_loop(0) == fix(E_OK));
}

TEST_CASE("a device error is audited and ends the event", "[core][device]") {
    Machine m;
    StubDevice& dev = install(m);
    dev.fail = E_BOUNDS;
    std::vector<Error> audits;
    m.set_audit_fn([&](const Audit& a) { audits.push_back(a.error); });
    test::send(m, device_cap(KEY), fix(1));
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(audits == std::vector<Error>{E_BOUNDS});
}

TEST_CASE("proxies route to their device and are dropped by the sweep", "[core][device]") {
    Machine m;
    StubDevice& dev = install(m);
    DeviceContext ctx{m};
    const Word proxy = ctx.reserve_proxy(device_cap(KEY), fix(3)).value();
    CHECK(m.device_id(proxy) == KEY);
    test::send(m, proxy, fix(8));
    CHECK(m.run_loop(0) == fix(E_OK));  // collects at idle
    CHECK(dev.received == std::vector<Word>{fix(8)});
    CHECK(dev.dropped == std::vector<Word>{proxy});
}

TEST_CASE("the run loop waits for pending host work", "[core][device]") {
    Machine m{keep_all()};
    StubDevice& dev = install(m);
    QuadBuilder b;
    b.label("sink").end_commit();
    b.load(m);
    dev.reply_to = test::make_actor(m, b.at("sink"));
    dev.polls_left = 3;
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(dev.polls_left == 0);
}

TEST_CASE("words a device holds survive collection", "[core][device]") {
    Machine m;
    StubDevice& dev = install(m);
    const Word actor = test::make_actor(m, Word::rom(16));
    dev.held = actor;
    m.gc_collect();
    CHECK(m.free_count() == 0);
}
