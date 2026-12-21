// The timer device, key 2 (uFork timer_dev.md, wasm timer_dev.rs): the
// delayed-message request `delay,target,message` and the requestor request
// `to_cancel,callback,delay,result`, with delays in milliseconds of the host
// clock. The event to deliver is reserved with the request; the device holds
// it as a collector root until it fires or is cancelled.
#pragma once

#include <cstdint>
#include <map>

#include "ufork/core/device.hpp"

namespace ufork::devices {

class TimerDevice final : public Device {
public:
    TimerDevice() = default;

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;
    [[nodiscard]] std::optional<Wakeup> pending() const override;
    void poll(DeviceContext& ctx) override;
    void roots(std::vector<Word>& out) const override;

    [[nodiscard]] std::size_t active() const noexcept { return timers_.size(); }

private:
    struct Timer {
        Num id;
        Word event;
    };
    // Starts a timer for `event`; returns its id, the handle of its proxy.
    [[nodiscard]] std::expected<Num, Error> start(DeviceContext& ctx, Word delay, Word sponsor,
                                                  Word target, Word message);
    void cancel(Num id);

    std::multimap<std::uint64_t, Timer> timers_;  // by deadline, then request order
    Num next_id_ = 0;
};

}  // namespace ufork::devices
