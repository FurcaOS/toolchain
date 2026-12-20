#include <catch2/catch_test_macros.hpp>

#include <array>
#include <cstdint>
#include <limits>

#include "ufork/elf/byte_reader.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {
constexpr std::array<std::byte, 10> DATA{
    std::byte{0x01}, std::byte{0x02}, std::byte{0x03}, std::byte{0x04}, std::byte{0x05},
    std::byte{0x06}, std::byte{0x07}, std::byte{0x08}, std::byte{0x09}, std::byte{0x0A}};
}

TEST_CASE("little-endian reads", "[elf][reader]") {
    const ByteReader r{DATA};
    CHECK(r.u8(0, "x").value() == 0x01);
    CHECK(r.u16(0, "x").value() == 0x0201);
    CHECK(r.u32(1, "x").value() == 0x05040302);
    CHECK(r.u64(2, "x").value() == 0x0A09080706050403);
}

TEST_CASE("reads at the end of the span", "[elf][reader]") {
    const ByteReader r{DATA};
    CHECK(r.u16(8, "x").has_value());
    const auto e = r.u16(9, "the field");
    REQUIRE_FALSE(e.has_value());
    CHECK(e.error().kind == LoadErrorKind::truncated);
    CHECK(e.error().offset == 9);
    CHECK(e.error().message.find("the field") != std::string::npos);
    CHECK_FALSE(r.u8(10, "x").has_value());
    CHECK(r.range(10, 0, "x").has_value());
}

TEST_CASE("a range whose end overflows 64 bits", "[elf][reader]") {
    const ByteReader r{DATA};
    constexpr auto max = std::numeric_limits<std::uint64_t>::max();
    CHECK_FALSE(r.range(2, max, "x").has_value());
    CHECK_FALSE(r.range(max, 2, "x").has_value());
    CHECK_FALSE(r.u64(max - 3, "x").has_value());
    CHECK_FALSE(in_bounds(max, 1, max));
    CHECK(in_bounds(max, 0, max));
}

TEST_CASE("load errors print their offset", "[elf][reader]") {
    CHECK(LoadError{LoadErrorKind::header, "bad", 0x80}.to_string() == "offset 0x80: bad");
    CHECK(LoadError{LoadErrorKind::header, "bad", std::nullopt}.to_string() == "bad");
}
