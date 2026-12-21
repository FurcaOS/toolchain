// The host device: routing to dynamic devices through proxies.
#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/devices/host.hpp"
#include "ufork/devices/keys.hpp"

using namespace ufork;
using test::Recorder;

namespace {

const Word REC = device_cap(test::RECORDER_KEY);
constexpr std::int64_t COUNTER_KEY = 200;

// A dynamic device: a request `cust` to the device makes a new object and
// sends its number; a request `cust` to an object sends the object's number
// times ten. It records the objects it was told to drop.
class Counter final : public devices::DynamicDevice {
public:
    std::vector<Num> dropped;
    Num made = 0;
    Status handle_event(devices::HostContext& ctx, Num object, const EventRef& e) override {
        if (object == 0) return ctx.device().send(e.sponsor, e.message, fix(++made));
        return ctx.device().send(e.sponsor, e.message, fix(object * 10));
    }
    void drop_object(devices::HostContext&, Num object) override { dropped.push_back(object); }
};

struct Rig {
    Machine m;
    Recorder* rec = nullptr;
    devices::HostDevice* host = nullptr;
    Counter* counter = nullptr;
    std::vector<Error> errors;

    Rig() {
        auto h = std::make_unique<devices::HostDevice>();
        auto c = std::make_unique<Counter>();
        counter = c.get();
        h->serve(COUNTER_KEY, std::move(c));
        host = h.get();
        m.install_device(devices::HOST_KEY, std::move(h));
        auto r = std::make_unique<Recorder>();
        rec = r.get();
        m.install_device(test::RECORDER_KEY, std::move(r));
        m.set_audit_fn([this](const Audit& a) { errors.push_back(a.error); });
    }
    Word proxy(Num object) {
        DeviceContext ctx{m};
        return host->make_proxy(ctx, COUNTER_KEY, object).value();
    }
    std::vector<Word> ask(Word target, Word msg) {
        const std::size_t before = rec->received.size();
        test::send(m, target, msg);
        REQUIRE(m.run_loop(0) == fix(E_OK));
        return {rec->received.begin() + static_cast<std::ptrdiff_t>(before), rec->received.end()};
    }
};

}  // namespace

TEST_CASE("requests to host proxies reach the dynamic device", "[devices][host]") {
    Rig r;
    CHECK(r.host->serves(COUNTER_KEY));
    CHECK_FALSE(r.host->serves(devices::FS_KEY));
    DeviceContext ctx{r.m};
    const Word dev = r.host->device_proxy(ctx, COUNTER_KEY).value();
    CHECK(r.m.is_device(dev));
    CHECK(r.ask(dev, REC) == std::vector<Word>{fix(1)});
    CHECK(r.ask(r.proxy(4), REC) == std::vector<Word>{fix(40)});
    CHECK_FALSE(r.host->device_proxy(ctx, devices::FS_KEY));
    CHECK(r.errors.empty());
}

TEST_CASE("a stale handle and the host device itself fail", "[devices][host]") {
    Rig r;
    DeviceContext ctx{r.m};
    const Word stale = ctx.reserve_proxy(device_cap(devices::HOST_KEY), fix(999)).value();
    CHECK(r.ask(stale, REC).empty());
    CHECK(r.ask(device_cap(devices::HOST_KEY), REC).empty());
    CHECK(r.errors == std::vector<Error>{E_BOUNDS, E_BOUNDS});
}

TEST_CASE("an object is dropped with its last proxy", "[devices][host]") {
    Rig r;
    const Word a = r.proxy(5);
    (void)a;
    const Word b = r.proxy(6);
    test::send(r.m, b, REC);  // keeps b alive until the event runs
    r.m.gc_collect();
    CHECK(r.counter->dropped == std::vector<Num>{5});
    CHECK(r.host->live_proxies() == 1);
    CHECK(r.m.run_loop(0) == fix(E_OK));  // runs b's event
    CHECK(r.rec->received == std::vector<Word>{fix(60)});
    r.m.gc_collect();
    CHECK(r.counter->dropped == std::vector<Num>{5, 6});
    CHECK(r.host->live_proxies() == 0);
}
