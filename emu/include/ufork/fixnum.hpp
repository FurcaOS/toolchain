// Fixnum arithmetic on 63 bits (emulator design §7.2).
//
// Every operation is done on std::uint64_t and the result is wrapped into the
// fixnum range by Word::from_fix, so that a wrap-around is never signed
// overflow, which is undefined behaviour in C++.
#pragma once

#include <cstdint>
#include <optional>
#include <utility>

#include "ufork/word.hpp"

namespace ufork::fixnum {

inline constexpr Raw MASK63 = 0x7FFF'FFFF'FFFF'FFFF;  // the 63 bits of a fixnum

[[nodiscard]] constexpr Raw bits(Num n) noexcept {
    return static_cast<Raw>(n);
}

// The fixnum whose 63 bits are those of r.
[[nodiscard]] constexpr Num wrap(Raw r) noexcept {
    return Word::from_fix(static_cast<Num>(r)).fix();
}

[[nodiscard]] constexpr Num add(Num a, Num b) noexcept {
    return wrap(bits(a) + bits(b));
}
[[nodiscard]] constexpr Num sub(Num a, Num b) noexcept {
    return wrap(bits(a) - bits(b));
}
[[nodiscard]] constexpr Num mul(Num a, Num b) noexcept {
    return wrap(bits(a) * bits(b));
}

// Euclidean division: a = q * b + r with 0 <= r < |b|; nothing for b = 0,
// which the instruction turns into `#? #?`. The one quotient outside the
// range, -2^62 / -1 = 2^62, wraps to -2^62.
[[nodiscard]] constexpr std::optional<std::pair<Num, Num>> div_euclid(Num a, Num b) noexcept {
    if (b == 0) return std::nullopt;
    // Both operands are fixnums, so a / b cannot overflow int64.
    Num q = a / b;
    Num r = a % b;
    if (r < 0) {
        if (b > 0) {
            q -= 1;
            r += b;
        } else {
            q += 1;
            r -= b;
        }
    }
    return std::pair{wrap(bits(q)), r};
}

// Shifts and rotations work on the 63 bits of a fixnum as uFork core.rs's
// `bitsr` works on 31: a negative count shifts the other way. `bitsr` loops
// once per bit; these compute the same result directly, so the running time
// does not depend on the count.
namespace detail {

inline constexpr Raw MSB63 = Raw{1} << 62;

[[nodiscard]] constexpr Raw magnitude(Num count) noexcept {
    // |count| for any fixnum count, without negating INT64_MIN.
    return count < 0 ? Raw{0} - static_cast<Raw>(count) : static_cast<Raw>(count);
}

[[nodiscard]] constexpr Raw left(Raw a, Raw k, bool rotate) noexcept {
    if (rotate) {
        k %= 63;
        if (k == 0) return a;
        return ((a << k) | (a >> (63 - k))) & MASK63;
    }
    if (k >= 63) return 0;
    return (a << k) & MASK63;
}

[[nodiscard]] constexpr Raw right(Raw a, Raw k, bool carry, bool rotate) noexcept {
    if (rotate) {
        k %= 63;
        if (k == 0) return a;
        return ((a >> k) | (a << (63 - k))) & MASK63;
    }
    const bool negative = carry && (a & MSB63) != 0;
    if (k >= 63) return negative ? MASK63 : 0;
    Raw r = a >> k;
    if (negative) r |= MASK63 & ~(MASK63 >> k);
    return r;
}

// core.rs `bitsr(n, i, carry, rotate)`: i < 0 shifts left by -i, i > 0 right by i.
[[nodiscard]] constexpr Num bitsr(Num n, Num i, bool carry, bool rotate) noexcept {
    const Raw a = bits(n) & MASK63;
    if (i < 0) return wrap(left(a, magnitude(i), rotate));
    if (i > 0) return wrap(right(a, magnitude(i), carry, rotate));
    return wrap(a);
}

// -count, for a fixnum count; the negation of -2^62 is 2^62, which int64 holds.
[[nodiscard]] constexpr Num negate(Num count) noexcept {
    return -count;
}

}  // namespace detail

[[nodiscard]] constexpr Num lsl(Num n, Num count) noexcept {
    return detail::bitsr(n, detail::negate(count), false, false);
}
[[nodiscard]] constexpr Num lsr(Num n, Num count) noexcept {
    return detail::bitsr(n, count, false, false);
}
[[nodiscard]] constexpr Num asr(Num n, Num count) noexcept {
    return detail::bitsr(n, count, true, false);
}
[[nodiscard]] constexpr Num rol(Num n, Num count) noexcept {
    return detail::bitsr(n, detail::negate(count), false, true);
}
[[nodiscard]] constexpr Num ror(Num n, Num count) noexcept {
    return detail::bitsr(n, count, false, true);
}

}  // namespace ufork::fixnum
