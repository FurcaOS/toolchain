#include <catch2/catch_test_macros.hpp>

#include "ufork/fixnum.hpp"

using namespace ufork;
using namespace ufork::fixnum;

namespace {

// A direct port of uFork core.rs `bitsr`, widened from 31 to 63 bits: the
// oracle for the shifts and rotations, which compute the result without a loop.
Num bitsr_oracle(Num n, Num nn, bool carry, bool rotate) {
    constexpr Raw FIX_NUM = 0x7FFF'FFFF'FFFF'FFFF;
    constexpr Raw FIX_OVF = 0x8000'0000'0000'0000;
    constexpr Raw FIX_MSB = 0x4000'0000'0000'0000;
    constexpr Raw FIX_LSB = 0x0000'0000'0000'0001;
    Raw a = static_cast<Raw>(n) & FIX_NUM;
    Num i = nn;
    while (i < 0) {
        a <<= 1;
        if (rotate && (a & FIX_OVF) != 0) a |= FIX_LSB;
        i += 1;
    }
    while (i > 0) {
        if ((rotate && (a & FIX_LSB) != 0) || (carry && (a & FIX_MSB) != 0)) a |= FIX_OVF;
        a >>= 1;
        i -= 1;
    }
    return Word::from_raw(a | FIX_OVF).fix();
}

constexpr Num EDGES[] = {
    0,
    1,
    -1,
    2,
    -2,
    FIX_MAX,
    FIX_MIN,
    0x1555'5555'5555'5555,
    -0x1555'5555'5555'5556,
    0x0123'4567'89AB'CDEF,
};

}  // namespace

TEST_CASE("shifts and rotations match the per-bit bitsr for counts up to 130", "[fixnum]") {
    for (Num n : EDGES) {
        for (Num c = -130; c <= 130; ++c) {
            INFO("n = " << n << ", count = " << c);
            CHECK(lsl(n, c) == bitsr_oracle(n, -c, false, false));
            CHECK(lsr(n, c) == bitsr_oracle(n, c, false, false));
            CHECK(asr(n, c) == bitsr_oracle(n, c, true, false));
            CHECK(rol(n, c) == bitsr_oracle(n, -c, false, true));
            CHECK(ror(n, c) == bitsr_oracle(n, c, false, true));
        }
    }
}

TEST_CASE("long shifts", "[fixnum]") {
    CHECK(lsl(1, 63) == 0);
    CHECK(lsl(1, 62) == FIX_MIN);
    CHECK(asr(-1, Num{1} << 40) == -1);
    CHECK(asr(FIX_MAX, Num{1} << 40) == 0);
    CHECK(lsr(-1, Num{1} << 40) == 0);
    CHECK(lsr(-1, 1) == FIX_MAX);
    CHECK(lsl(1, FIX_MIN) == 0);   // a count of -2^62 shifts right
    CHECK(asr(-8, FIX_MIN) == 0);  // ... and asr by -2^62 shifts left
}

TEST_CASE("rotations through bit 62", "[fixnum]") {
    CHECK(ror(1, 1) == FIX_MIN);
    CHECK(rol(1, 64) == 2);
    CHECK(rol(1, 63) == 1);
    CHECK(ror(1, (Num{1} << 40) * 63) == 1);
    CHECK(rol(FIX_MIN, 1) == 1);
}
