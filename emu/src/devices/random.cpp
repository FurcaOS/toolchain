#include "ufork/devices/random.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cstddef>
#include <cstdlib>
#include <limits>

#if defined(__linux__)
#include <sys/random.h>
#endif

#include "ufork/core/machine.hpp"
#include "ufork/fixnum.hpp"

namespace ufork::devices {

std::uint64_t SecureRandom::next() {
    std::array<std::byte, sizeof(std::uint64_t)> bytes{};
#if defined(__linux__)
    std::size_t done = 0;
    while (done < bytes.size()) {
        const ssize_t got = ::getrandom(bytes.data() + done, bytes.size() - done, 0);
        if (got < 0) continue;  // EINTR
        done += static_cast<std::size_t>(got);
    }
#else
    ::arc4random_buf(bytes.data(), bytes.size());
#endif
    return std::bit_cast<std::uint64_t>(bytes);
}

Num uniform(RandomSource& source, Num a, Num b) {
    const Num lo = std::min(a, b);
    const Num hi = std::max(a, b);
    // Fixnums have 63 bits, so the span fits in 64 bits.
    const std::uint64_t span = static_cast<std::uint64_t>(hi) - static_cast<std::uint64_t>(lo) + 1;
    constexpr std::uint64_t top = std::numeric_limits<std::uint64_t>::max();
    const std::uint64_t limit = top - (top % span + 1) % span;  // a multiple of span, minus 1
    std::uint64_t r = 0;
    do {
        r = source.next();
    } while (r > limit);
    return static_cast<Num>(static_cast<std::uint64_t>(lo) + r % span);
}

Status RandomDevice::handle_event(DeviceContext& ctx, const EventRef& e) {
    const Word msg = e.message;
    if (msg.is_cap()) {  // customer
        return ctx.send(e.sponsor, msg, fix(fixnum::wrap(source_->next())));
    }
    const Word cust = ctx.nth(msg, 1);
    if (!cust.is_cap()) return std::unexpected(E_NOT_CAP);
    if (const Word limit = ctx.nth(msg, -1); limit.is_fix()) {  // customer,limit
        return ctx.send(e.sponsor, cust, fix(uniform(*source_, 0, limit.fix())));
    }
    const Word a = ctx.nth(msg, 2);  // customer,a,b
    const Word b = ctx.nth(msg, -2);
    if (!a.is_fix() || !b.is_fix()) return std::unexpected(E_NOT_FIX);
    return ctx.send(e.sponsor, cust, fix(uniform(*source_, a.fix(), b.fix())));
}

}  // namespace ufork::devices
