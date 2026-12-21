#include "ufork/devices/timer.hpp"

#include <algorithm>

#include "ufork/core/machine.hpp"

namespace ufork::devices {

namespace {

// Delays beyond this, about 35 years, are cut to it.
constexpr Num MAX_DELAY_MS = Num{1} << 40;

}  // namespace

std::expected<Num, Error> TimerDevice::start(DeviceContext& ctx, Word delay, Word sponsor,
                                             Word target, Word message) {
    Machine& m = ctx.machine();
    const auto ep = m.reserve(Quad{sponsor, target, message, NIL});
    if (!ep) return std::unexpected(E_NO_MEM);
    const Num ms = std::clamp<Num>(delay.fix(), 0, MAX_DELAY_MS);
    const std::uint64_t at = m.clock().now_us() + static_cast<std::uint64_t>(ms) * 1000;
    const Num id = next_id_++;
    timers_.emplace(at, Timer{id, *ep});
    return id;
}

void TimerDevice::cancel(Num id) {
    const auto it = std::find_if(timers_.begin(), timers_.end(),
                                 [&](const auto& entry) { return entry.second.id == id; });
    if (it != timers_.end()) timers_.erase(it);  // the event becomes garbage
}

Status TimerDevice::handle_event(DeviceContext& ctx, const EventRef& e) {
    Machine& m = ctx.machine();
    const Word self = Machine::cap_to_ptr(e.target);
    if (m.get(self)[T] == PROXY_T) {  // a cancel capability: stop the timer
        if (const Word handle = m.get(self)[Y]; handle.is_fix()) cancel(handle.fix());
        m.set_y(self, UNDEF);
        return {};
    }
    const Word arg1 = ctx.nth(e.message, 1);
    if (arg1.is_fix()) {  // delay,target,message
        const Word target = ctx.nth(e.message, 2);
        if (!target.is_cap()) return std::unexpected(E_NOT_CAP);
        const auto id = start(ctx, arg1, e.sponsor, target, ctx.nth(e.message, -2));
        if (!id) return std::unexpected(id.error());
        return {};
    }
    // to_cancel,callback,delay,result
    const Word to_cancel = arg1;
    const Word callback = ctx.nth(e.message, 2);
    if (!callback.is_cap()) return std::unexpected(E_NOT_CAP);
    const Word delay = ctx.nth(e.message, 3);
    if (!delay.is_fix()) return std::unexpected(E_NOT_FIX);
    const auto id = start(ctx, delay, e.sponsor, callback, ctx.nth(e.message, -3));
    if (!id) return std::unexpected(id.error());
    if (to_cancel.is_cap()) {
        const auto proxy = ctx.reserve_proxy(e.target, fix(*id));
        if (!proxy) return std::unexpected(proxy.error());
        return ctx.send(e.sponsor, to_cancel, *proxy);
    }
    return {};
}

std::optional<Wakeup> TimerDevice::pending() const {
    if (timers_.empty()) return std::nullopt;
    return Wakeup{timers_.begin()->first};
}

void TimerDevice::poll(DeviceContext& ctx) {
    Machine& m = ctx.machine();
    const std::uint64_t now = m.clock().now_us();
    while (!timers_.empty() && timers_.begin()->first <= now) {
        m.event_enqueue(timers_.begin()->second.event);
        timers_.erase(timers_.begin());
    }
}

void TimerDevice::roots(std::vector<Word>& out) const {
    for (const auto& [at, timer] : timers_)
        out.push_back(timer.event);
}

}  // namespace ufork::devices
