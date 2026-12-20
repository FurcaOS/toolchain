#include <catch2/catch_test_macros.hpp>

#include "support/byte_buffer.hpp"
#include "ufork/elf/symbols.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

void symbol(test::ByteBuffer& b, std::uint32_t name, std::uint8_t type, std::uint16_t shndx,
            std::uint64_t value, std::uint64_t size) {
    b.u32(name);
    b.u8((STB_GLOBAL << 4) | type);
    b.u8(0);
    b.u16(shndx);
    b.u64(value);
    b.u64(size);
}

void section(test::ByteBuffer& b, std::uint32_t type, std::uint64_t offset, std::uint64_t size,
             std::uint32_t link) {
    b.u32(0);
    b.u32(type);
    b.u64(0);
    b.u64(0);
    b.u64(offset);
    b.u64(size);
    b.u32(link);
    b.u32(0);
    b.u64(8);
    b.u64(type == SHT_SYMTAB ? 24 : 0);
}

// A file with a header, .symtab with two functions, and its string table.
test::ByteBuffer file_with_symtab() {
    auto b = test::elf_header(ET_EXEC, 0x200, 0);
    const std::size_t strtab = b.size();
    b.u8(0);
    b.str("a::boot");
    b.u8(0);  // 1
    b.str("a::other");
    b.u8(0);  // 9
    b.str(".rom");
    b.u8(0);  // 18
    const std::size_t strsize = b.size() - strtab;
    b.align(8);
    const std::size_t symtab = b.size();
    b.zeros(24);
    symbol(b, 1, STT_FUNC, 1, 0x110, 0xc0);
    symbol(b, 9, STT_FUNC, 1, 0x300, 0x40);
    symbol(b, 18, STT_SECTION, 1, 0x0, 0);
    const std::size_t symsize = b.size() - symtab;
    const std::size_t shoff = b.size();
    b.zeros(64);
    section(b, SHT_STRTAB, strtab, strsize, 0);
    section(b, SHT_SYMTAB, symtab, symsize, 1);
    b.set_u64(40, shoff);
    b.set_u16(60, 3);
    return b;
}

}  // namespace

TEST_CASE("symbols of .symtab by address", "[elf][symbols]") {
    const auto b = file_with_symtab();
    const ByteReader r{b.span()};
    const auto map = read_static_symbols(r, read_header(r).value());
    REQUIRE(map.has_value());
    CHECK(map->symbols().size() == 2);
    CHECK_FALSE(map->nearest(0x100).has_value());
    const auto at = map->nearest(0x1d0);
    REQUIRE(at.has_value());
    CHECK(at->name == "a::boot");
    CHECK(at->offset == 0xc0);
    CHECK(map->nearest(0x110)->offset == 0);
    CHECK(map->nearest(0x2ff)->name == "a::boot");
    CHECK(map->nearest(0x310)->name == "a::other");
}

TEST_CASE("a file without section headers", "[elf][symbols]") {
    const auto b = test::elf_header(ET_EXEC, 0x200, 0);
    const ByteReader r{b.span()};
    const auto map = read_static_symbols(r, read_header(r).value());
    REQUIRE(map.has_value());
    CHECK(map->empty());
}

TEST_CASE("a name outside the string table", "[elf][symbols]") {
    auto b = file_with_symtab();
    const ByteReader r0{b.span()};
    const auto h = read_header(r0).value();
    const auto sections = read_section_headers(r0, h).value();
    b.set_u32(sections[2].offset + 24, 999);  // the name of the first symbol
    const ByteReader r{b.span()};
    const auto map = read_static_symbols(r, h);
    REQUIRE_FALSE(map.has_value());
    CHECK(map.error().kind == LoadErrorKind::symbol);
}
