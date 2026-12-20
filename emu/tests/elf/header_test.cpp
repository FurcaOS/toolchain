#include <catch2/catch_test_macros.hpp>

#include "support/byte_buffer.hpp"
#include "ufork/elf/elf.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

test::ByteBuffer two_segment_image() {
    auto b = test::elf_header(ET_EXEC, 0x200, 2);
    const std::uint64_t data = 64 + 2 * 56;
    test::program_header(b, PT_LOAD, PF_R | PF_X, data, 0, 64, 32);
    test::program_header(b, PT_NOTE, PF_R, data + 64, 0, 0, 4);
    b.zeros(64);
    return b;
}

}  // namespace

TEST_CASE("a valid header and its program headers", "[elf][header]") {
    const auto b = two_segment_image();
    const ByteReader r{b.span()};
    const auto h = read_header(r);
    REQUIRE(h.has_value());
    CHECK(h->type == ET_EXEC);
    CHECK(h->entry == 0x200);
    CHECK(h->phnum == 2);
    const auto ph = read_program_headers(r, *h);
    REQUIRE(ph.has_value());
    REQUIRE(ph->size() == 2);
    CHECK((*ph)[0].type == PT_LOAD);
    CHECK((*ph)[0].flags == (PF_R | PF_X));
    CHECK((*ph)[0].offset == 176);
    CHECK((*ph)[0].filesz == 64);
    CHECK((*ph)[1].type == PT_NOTE);
}

TEST_CASE("a 32-bit file", "[elf][header]") {
    auto b = two_segment_image();
    b.set_u8(4, ELFCLASS32);
    const auto h = read_header(ByteReader{b.span()});
    REQUIRE_FALSE(h.has_value());
    CHECK(h.error().kind == LoadErrorKind::header);
    CHECK(h.error().message.find("only 64-bit words are supported") != std::string::npos);
}

TEST_CASE("a foreign machine", "[elf][header]") {
    auto b = two_segment_image();
    b.set_u16(18, 0xB7);
    const auto h = read_header(ByteReader{b.span()});
    REQUIRE_FALSE(h.has_value());
    CHECK(h.error().message == "e_machine is 0xb7, expected 0x5546");
    CHECK(h.error().offset == 18);
}

TEST_CASE("a relocatable object", "[elf][header]") {
    auto b = two_segment_image();
    b.set_u16(16, ET_REL);
    const auto h = read_header(ByteReader{b.span()});
    REQUIRE_FALSE(h.has_value());
    CHECK(h.error().message.find("objects must be linked first") != std::string::npos);
}

TEST_CASE("other header fields", "[elf][header]") {
    SECTION("big-endian") {
        auto b = two_segment_image();
        b.set_u8(5, ELFDATA2MSB);
        CHECK_FALSE(read_header(ByteReader{b.span()}).has_value());
    }
    SECTION("16-bit words") {
        auto b = two_segment_image();
        b.set_u32(48, EF_UFORK_WORD16);
        CHECK(read_header(ByteReader{b.span()}).error().message == "e_flags is 0x1, expected 0");
    }
    SECTION("not ELF") {
        auto b = two_segment_image();
        b.set_u8(1, 'X');
        CHECK(read_header(ByteReader{b.span()}).error().message == "not an ELF file");
    }
    SECTION("ET_DYN is accepted") {
        auto b = two_segment_image();
        b.set_u16(16, ET_DYN);
        CHECK(read_header(ByteReader{b.span()}).has_value());
    }
}

TEST_CASE("a file truncated inside the program headers", "[elf][header]") {
    auto b = two_segment_image();
    b.bytes.resize(64 + 56 + 20);
    const ByteReader r{b.span()};
    const auto h = read_header(r);
    REQUIRE(h.has_value());
    const auto ph = read_program_headers(r, *h);
    REQUIRE_FALSE(ph.has_value());
    CHECK(ph.error().kind == LoadErrorKind::truncated);
    CHECK(ph.error().message.find("program header table") != std::string::npos);
    CHECK(ph.error().offset == 64);
}

TEST_CASE("a file truncated before the end of the header", "[elf][header]") {
    auto b = two_segment_image();
    b.bytes.resize(40);
    const auto h = read_header(ByteReader{b.span()});
    REQUIRE_FALSE(h.has_value());
    CHECK(h.error().kind == LoadErrorKind::truncated);
}

TEST_CASE("a segment whose size overflows", "[elf][header]") {
    auto b = two_segment_image();
    b.set_u64(64 + 8, 0xFFFF'FFFF'FFFF'FFF0);  // p_offset of the first header
    const ByteReader r{b.span()};
    const auto ph = read_program_headers(r, read_header(r).value());
    REQUIRE_FALSE(ph.has_value());
    CHECK(ph.error().kind == LoadErrorKind::truncated);
    CHECK(ph.error().offset == 64);
}
