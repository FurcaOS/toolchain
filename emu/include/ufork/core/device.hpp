// Devices (emulator design §9.1): actors in reserved RAM whose code is the
// fixnum of their key. An event to a device calls its handler on the host.
#pragma once

#include <cstdint>
#include <expected>
#include <optional>
#include <vector>

#include "ufork/error.hpp"
#include "ufork/word.hpp"

namespace ufork {

class Machine;

// An event delivered to a device. The event quad is reclaimed by the
// collector, as in core.rs; handlers do not free it.
struct EventRef {
    Word ep = UNDEF;
    Word sponsor = UNDEF;
    Word target = UNDEF;  // the device's capability, or a proxy it made
    Word message = UNDEF;
};

// When a device's host work may be ready, in microseconds of the host clock;
// 0 means now.
struct Wakeup {
    std::uint64_t at_us = 0;
};

using Status = std::expected<void, Error>;

// What a device may do with the machine while it handles an event.
class DeviceContext {
public:
    explicit DeviceContext(Machine& m) noexcept : m_{m} {}

    [[nodiscard]] Machine& machine() noexcept { return m_; }
    // Sends `msg` to the actor `target` under `sponsor`, without quota.
    [[nodiscard]] Status send(Word sponsor, Word target, Word msg) noexcept;
    // A proxy capability for `device` with a handle (blob device).
    [[nodiscard]] std::expected<Word, Error> reserve_proxy(Word device, Word handle) noexcept;
    [[nodiscard]] Word nth(Word list, std::int64_t n) const noexcept;

private:
    Machine& m_;
};

class Device {
public:
    virtual ~Device() = default;
    Device(const Device&) = delete;
    Device& operator=(const Device&) = delete;
    Device(Device&&) = delete;
    Device& operator=(Device&&) = delete;

    [[nodiscard]] virtual Status handle_event(DeviceContext& ctx, const EventRef& event) = 0;
    // A proxy this device made was collected.
    virtual void drop_proxy(DeviceContext& /*ctx*/, Word /*proxy*/) {}
    // Host work in progress, and when it may be ready.
    [[nodiscard]] virtual std::optional<Wakeup> pending() const { return std::nullopt; }
    // Turns finished host work into events.
    virtual void poll(DeviceContext& /*ctx*/) {}
    // Words the device holds for the host; roots for the collector.
    virtual void roots(std::vector<Word>& /*out*/) const {}
    // The keys of the dynamic devices this device serves (the host device):
    // they count as installed, and `grant` gives a capability for each.
    [[nodiscard]] virtual std::vector<std::int64_t> served() const { return {}; }
    [[nodiscard]] virtual std::expected<Word, Error> grant(DeviceContext& /*ctx*/,
                                                           std::int64_t /*key*/) {
        return std::unexpected(E_BOUNDS);
    }

protected:
    Device() = default;
};

}  // namespace ufork
