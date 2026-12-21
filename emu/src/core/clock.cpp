#include "ufork/core/clock.hpp"

#include <thread>

#include "ufork/core/machine.hpp"

namespace ufork {

std::uint64_t RealClock::now_us() const {
    const auto d = std::chrono::steady_clock::now() - start_;
    return static_cast<std::uint64_t>(
        std::chrono::duration_cast<std::chrono::microseconds>(d).count());
}

void RealClock::wait_until(std::uint64_t at_us) {
    std::this_thread::sleep_until(start_ + std::chrono::microseconds(at_us));
}

std::uint64_t VirtualClock::now_us() const {
    return static_cast<std::uint64_t>(m_.instructions()) + skipped_;
}

void VirtualClock::wait_until(std::uint64_t at_us) {
    if (const std::uint64_t now = now_us(); at_us > now) skipped_ += at_us - now;
}

}  // namespace ufork
