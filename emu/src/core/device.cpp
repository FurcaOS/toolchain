// The device interface (emulator design §9.1; uFork core.rs device_id,
// install_device, process_event for devices).
#include "ufork/core/device.hpp"

#include <algorithm>
#include <utility>

#include "ufork/core/machine.hpp"

namespace ufork {

namespace {

// Whether the dynamic device `key` is one of those that `d` serves.
bool serves(const Device& d, std::int64_t key) {
    const auto keys = d.served();
    return std::ranges::find(keys, key) != keys.end();
}

}  // namespace

Status DeviceContext::send(Word sponsor, Word target, Word msg) noexcept {
    if (!m_.typeq(ACTOR_T, target)) return std::unexpected(E_NOT_CAP);
    const auto ep = m_.reserve(Quad{sponsor, target, msg, NIL});
    if (!ep) return std::unexpected(E_NO_MEM);
    m_.event_enqueue(*ep);
    return {};
}

std::expected<Word, Error> DeviceContext::reserve_proxy(Word device, Word handle) noexcept {
    const auto p = m_.reserve(Quad{PROXY_T, device, handle, UNDEF});
    if (!p) return std::unexpected(E_NO_MEM);
    return Machine::ptr_to_cap(*p);
}

Word DeviceContext::nth(Word list, std::int64_t n) const noexcept {
    Word p = list;
    if (n == 0) return p;
    for (; n > 1; --n)
        p = m_.cdr(p);
    if (n == 1) return m_.car(p);
    for (; n < -1; ++n)
        p = m_.cdr(p);
    return m_.cdr(p);
}

void Machine::install_device(std::int64_t key, std::unique_ptr<Device> device) {
    devices_.at(static_cast<std::size_t>(key)) = std::move(device);
}

Device* Machine::device(std::int64_t key) const noexcept {
    if (key < 0 || static_cast<std::size_t>(key) >= DEVICE_MAX) return nullptr;
    return devices_[static_cast<std::size_t>(key)].get();
}

bool Machine::has_device(std::int64_t key) const {
    if (device(key) != nullptr) return true;
    return std::ranges::any_of(devices_,
                               [&](const auto& d) { return d != nullptr && serves(*d, key); });
}

std::vector<std::int64_t> Machine::device_keys() const {
    std::vector<std::int64_t> keys;
    for (std::size_t k = 0; k < DEVICE_MAX; ++k) {
        if (devices_[k] == nullptr) continue;
        keys.push_back(static_cast<std::int64_t>(k));
        const auto more = devices_[k]->served();
        keys.insert(keys.end(), more.begin(), more.end());
    }
    std::ranges::sort(keys);
    const auto [first, last] = std::ranges::unique(keys);
    keys.erase(first, last);
    return keys;
}

std::expected<Word, Error> Machine::grant_device(std::int64_t key) {
    if (device(key) != nullptr) return device_cap(key);
    for (const auto& d : devices_) {
        if (d != nullptr && serves(*d, key)) {
            DeviceContext ctx{*this};
            return d->grant(ctx, key);
        }
    }
    return std::unexpected(E_BOUNDS);
}

// The key of the device that handles events to `w`: a device actor, or a
// proxy or stub that leads to one (core.rs device_id).
std::optional<std::int64_t> Machine::device_id(Word w) const noexcept {
    if (!w.is_cap() && !w.is_ram()) return std::nullopt;
    Quad q = get(cap_to_ptr(w));
    for (int hop = 0; (q[T] == PROXY_T || q[T] == STUB_T) && hop < 4; ++hop) {
        q = get(cap_to_ptr(q[X]));
    }
    if (q[T] != ACTOR_T || !q[X].is_fix()) return std::nullopt;
    const std::int64_t id = q[X].fix();
    if (id < 0 || static_cast<std::size_t>(id) >= DEVICE_MAX) return std::nullopt;
    return id;
}

bool Machine::is_device(Word target) const noexcept {
    return device_id(target).has_value();
}

Result<void> Machine::device_event(Word target, Word ep) noexcept {
    const auto id = device_id(target);
    Device* dev = id ? device(*id) : nullptr;
    if (dev == nullptr) return {};  // core.rs ignores unavailable devices
    DeviceContext ctx{*this};
    const Quad e = get(ep);
    const auto r = dev->handle_event(ctx, EventRef{ep, e[T], e[X], e[Y]});
    if (r || is_recoverable(r.error()) || r.error() == E_NO_MEM) return r;
    // Any other error ends the event: no transaction to abort, but audited.
    if (audit_fn_) audit_fn_(Audit{r.error(), fix(r.error()), target, ep});
    return {};
}

void Machine::drop_proxy(Word proxy) noexcept {
    const auto id = device_id(proxy);
    if (!id) return;
    if (Device* dev = device(*id)) {
        DeviceContext ctx{*this};
        dev->drop_proxy(ctx, ptr_to_cap(proxy));
    }
}

bool Machine::poll_devices(bool wait) {
    std::optional<std::uint64_t> next;
    for (const auto& dev : devices_) {
        if (!dev) continue;
        if (const auto w = dev->pending()) next = next ? std::min(*next, w->at_us) : w->at_us;
    }
    if (!next) return false;
    if (wait && *next > clock_->now_us()) clock_->wait_until(*next);
    const std::uint64_t now = clock_->now_us();
    DeviceContext ctx{*this};
    for (const auto& dev : devices_) {
        if (!dev) continue;
        if (const auto w = dev->pending(); w && w->at_us <= now) dev->poll(ctx);
    }
    return true;
}

std::vector<Word> Machine::gc_extra_roots() const {
    std::vector<Word> out;
    for (const auto& dev : devices_) {
        if (dev) dev->roots(out);
    }
    return out;
}

}  // namespace ufork
