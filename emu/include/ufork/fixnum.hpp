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

}  // namespace ufork::fixnum
