#include <catch2/catch_test_macros.hpp>

#include <array>

#include "ufork/elf/relr.hpp"

using namespace ufork;
using namespace ufork::elf;

TEST_CASE("the example table of addendum A §12", "[elf][relr]") {
    const std::array<std::uint64_t, 2> entries{0x18, 0x0000811101991111};
    const auto offsets = decode_relr(entries, 0);
    REQUIRE(offsets.has_value());
    CHECK(*offsets == std::vector<std::uint64_t>{0x18, 0x38, 0x58, 0x78, 0x98, 0xb0, 0xb8, 0xd0,
                                                 0xd8, 0x118, 0x138, 0x158, 0x190});
}

TEST_CASE("a bitmap before any address", "[elf][relr]") {
    const std::array<std::uint64_t, 2> entries{0x3, 0x18};
    const auto offsets = decode_relr(entries, 0x400);
    REQUIRE_FALSE(offsets.has_value());
    CHECK(offsets.error().kind == LoadErrorKind::relocation);
    CHECK(offsets.error().offset == 0x400);
    CHECK(offsets.error().message.find(".relr.dyn") != std::string::npos);
}

TEST_CASE("an empty table", "[elf][relr]") {
    const auto offsets = decode_relr({}, 0);
    REQUIRE(offsets.has_value());
    CHECK(offsets->empty());
}

TEST_CASE("consecutive bitmaps cover 63 words each", "[elf][relr]") {
    // Address 0, then a full bitmap, then a bitmap with only its last bit.
    const std::array<std::uint64_t, 3> entries{0x0, ~std::uint64_t{0},
                                               (std::uint64_t{1} << 63) | 1};
    const auto offsets = decode_relr(entries, 0);
    REQUIRE(offsets.has_value());
    REQUIRE(offsets->size() == 1 + 63 + 1);
    CHECK((*offsets)[1] == 0x8);
    CHECK((*offsets)[63] == 63 * 8);
    CHECK(offsets->back() == 8 + 63 * 8 + 62 * 8);
}
