// The host device (uFork host_dev.md), reduced to what the emulator needs:
// routing requests to the dynamic devices it serves through proxies.
#include "ufork/devices/host.hpp"

#include <algorithm>

#include "ufork/core/machine.hpp"
#include "ufork/devices/keys.hpp"

namespace ufork::devices {

std::expected<Word, Error> HostContext::make_proxy(Num object) noexcept {
    return host_.make_proxy(ctx_, key_, object);
}

void HostDevice::serve(std::int64_t key, std::unique_ptr<DynamicDevice> device) {
    served_[key] = std::move(device);
}

DynamicDevice* HostDevice::dynamic(std::int64_t key) const noexcept {
    const auto it = served_.find(key);
    return it == served_.end() ? nullptr : it->second.get();
}

std::expected<Word, Error> HostDevice::device_proxy(DeviceContext& ctx, std::int64_t key) {
    if (!serves(key)) return std::unexpected(E_BOUNDS);
    return make_proxy(ctx, key, 0);
}

std::expected<Word, Error> HostDevice::make_proxy(DeviceContext& ctx, std::int64_t key,
                                                  Num object) noexcept {
    const Num handle = next_++;
    const auto p = ctx.reserve_proxy(device_cap(HOST_KEY), fix(handle));
    if (!p) return p;
    try {
        handles_[handle] = Endpoint{key, object};
    } catch (...) {
        return std::unexpected(E_NO_MEM);
    }
    return p;
}

// An event to a proxy goes to the dynamic device that its handle names; an
// event to the host device itself, whose protocol for installing dynamic
// devices is not offered, or to a stale handle, fails.
Status HostDevice::handle_event(DeviceContext& ctx, const EventRef& event) {
    Machine& m = ctx.machine();
    const Word target = Machine::cap_to_ptr(event.target);
    if (m.get(target)[T] != PROXY_T) return std::unexpected(E_BOUNDS);
    const Word handle = m.get(target)[Y];
    const auto it = handle.is_fix() ? handles_.find(handle.fix()) : handles_.end();
    if (it == handles_.end()) return std::unexpected(E_BOUNDS);
    DynamicDevice* dev = dynamic(it->second.key);
    if (dev == nullptr) return std::unexpected(E_BOUNDS);
    HostContext hc{ctx, *this, it->second.key};
    return dev->handle_event(hc, it->second.object, event);
}

void HostDevice::drop_proxy(DeviceContext& ctx, Word proxy) {
    const Word handle = ctx.machine().get(Machine::cap_to_ptr(proxy))[Y];
    if (!handle.is_fix()) return;
    const auto it = handles_.find(handle.fix());
    if (it == handles_.end()) return;
    const Endpoint e = it->second;
    handles_.erase(it);
    // The object goes when no other proxy names it.
    const bool shared = std::any_of(handles_.begin(), handles_.end(), [&](const auto& h) {
        return h.second.key == e.key && h.second.object == e.object;
    });
    if (shared) return;
    if (DynamicDevice* dev = dynamic(e.key)) {
        HostContext hc{ctx, *this, e.key};
        dev->drop_object(hc, e.object);
    }
}

std::optional<Wakeup> HostDevice::pending() const {
    std::optional<Wakeup> next;
    for (const auto& [key, dev] : served_) {
        if (const auto w = dev->pending()) {
            if (!next || w->at_us < next->at_us) next = w;
        }
    }
    return next;
}

void HostDevice::poll(DeviceContext& ctx) {
    for (const auto& [key, dev] : served_) {
        HostContext hc{ctx, *this, key};
        dev->poll(hc);
    }
}

std::vector<std::int64_t> HostDevice::served() const {
    std::vector<std::int64_t> keys;
    keys.reserve(served_.size());
    for (const auto& [key, dev] : served_)
        keys.push_back(key);
    return keys;
}

std::expected<Word, Error> HostDevice::grant(DeviceContext& ctx, std::int64_t key) {
    return device_proxy(ctx, key);
}

void HostDevice::roots(std::vector<Word>& out) const {
    for (const auto& [key, dev] : served_)
        dev->roots(out);
}

}  // namespace ufork::devices
