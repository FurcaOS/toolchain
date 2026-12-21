// The host clock (emulator design §9.1): microseconds since the start of the
// run, for the clock and timer devices and the run loop's idle wait.
#pragma once

#include <chrono>
#include <cstdint>

namespace ufork {

class Machine;

class HostClock {
public:
    virtual ~HostClock() = default;
    HostClock(const HostClock&) = delete;
    HostClock& operator=(const HostClock&) = delete;
    HostClock(HostClock&&) = delete;
    HostClock& operator=(HostClock&&) = delete;

    // Microseconds since the clock was made; never decreasing.
    [[nodiscard]] virtual std::uint64_t now_us() const = 0;
    // Returns when now_us() has reached `at_us`: the real clock sleeps, the
    // virtual clock jumps.
    virtual void wait_until(std::uint64_t at_us) = 0;

protected:
    HostClock() = default;
};

// The monotonic clock of the host.
class RealClock final : public HostClock {
public:
    RealClock() : start_{std::chrono::steady_clock::now()} {}
    [[nodiscard]] std::uint64_t now_us() const override;
    void wait_until(std::uint64_t at_us) override;

private:
    std::chrono::steady_clock::time_point start_;
};

// The clock of deterministic mode: 1 µs per instruction the machine has
// executed, plus the time skipped by wait_until.
class VirtualClock final : public HostClock {
public:
    explicit VirtualClock(const Machine& m) noexcept : m_{m} {}
    [[nodiscard]] std::uint64_t now_us() const override;
    void wait_until(std::uint64_t at_us) override;

private:
    const Machine& m_;
    std::uint64_t skipped_ = 0;
};

}  // namespace ufork
