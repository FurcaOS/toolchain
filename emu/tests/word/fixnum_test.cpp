#include <catch2/catch_test_macros.hpp>

#include "ufork/fixnum.hpp"

using namespace ufork;
using namespace ufork::fixnum;

TEST_CASE("add, sub and mul wrap around modulo 2^63", "[fixnum]") {
    CHECK(add(FIX_MAX, 1) == FIX_MIN);
    CHECK(sub(FIX_MIN, 1) == FIX_MAX);
    CHECK(add(FIX_MIN, FIX_MIN) == 0);
    CHECK(add(FIX_MAX, FIX_MAX) == -2);
    CHECK(mul(FIX_MAX, 2) == -2);
    CHECK(mul(FIX_MIN, -1) == FIX_MIN);
    CHECK(mul(Num{1} << 31, Num{1} << 31) == FIX_MIN);
    CHECK(add(-5, 3) == -2);
    CHECK(mul(-6, 7) == -42);
}

using P = std::pair<Num, Num>;

TEST_CASE("Euclidean division", "[fixnum]") {
    CHECK(div_euclid(-7, 2) == P{-4, 1});
    CHECK(div_euclid(7, 2) == P{3, 1});
    CHECK(div_euclid(7, -2) == P{-3, 1});
    CHECK(div_euclid(-7, -2) == P{4, 1});
    CHECK(div_euclid(-8, 2) == P{-4, 0});
    CHECK(div_euclid(FIX_MIN, -1) == P{FIX_MIN, 0});
    CHECK(div_euclid(FIX_MIN, 1) == P{FIX_MIN, 0});
    CHECK(div_euclid(FIX_MAX, FIX_MIN) == P{0, FIX_MAX});
    CHECK(div_euclid(FIX_MIN, FIX_MAX) == P{-2, FIX_MAX - 1});
    CHECK_FALSE(div_euclid(5, 0).has_value());
    CHECK_FALSE(div_euclid(0, 0).has_value());
}
