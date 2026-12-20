#include <catch2/catch_test_macros.hpp>

#include "support/hello_image.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/elf/symbols.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

std::vector<std::uint8_t> bytes_at(const std::vector<std::byte>& file, std::size_t at,
                                   std::size_t n) {
    std::vector<std::uint8_t> out;
    for (std::size_t i = 0; i < n; ++i)
        out.push_back(std::to_integer<std::uint8_t>(file.at(at + i)));
    return out;
}

}  // namespace

TEST_CASE("the 64-bit hello image of base §10.4", "[elf][golden]") {
    const auto spec = test::hello_image();
    REQUIRE(spec.rom.size() == 45);
    const auto file = write_image(spec);
    const ByteReader r{file};
    const auto h = read_header(r).value();
    CHECK(h.entry == 0x200);
    const auto ph = read_program_headers(r, h).value();
    CHECK(ph[0].offset == 0xc0);
    CHECK(ph[0].filesz == 0x5a0);
    CHECK(ph[0].vaddr == 0);
    CHECK(ph[1].offset == 0x660);

    // The entry quad at ^0010.
    CHECK(bytes_at(file, 0xc0 + 0x200, 32) ==
          std::vector<std::uint8_t>{0x0B, 0, 0, 0, 0, 0, 0, 0,    0x16, 0, 0, 0, 0, 0, 0, 0x80,
                                    0,    0, 0, 0, 0, 0, 0, 0x80, 0x11, 0, 0, 0, 0, 0, 0, 0});
    // q6 at ^0017, the address 0x2e0, after relocation.
    CHECK(bytes_at(file, 0xc0 + 0x2e0, 32) ==
          std::vector<std::uint8_t>{0x0B, 0, 0, 0, 0, 0, 0, 0, 0x02, 0, 0, 0, 0, 0, 0, 0x80,
                                    0x1D, 0, 0, 0, 0, 0, 0, 0, 0x18, 0, 0, 0, 0, 0, 0, 0});
    // The reason, #pattern,^0017.
    CHECK(spec.rom[0x1D] == Quad{PAIR_T, Word::rom(0x24), Word::rom(0x17), UNDEF});
    // The atoms point to #:symbol_t at ^002C.
    CHECK(spec.rom[0x1E] == Quad{Word::rom(0x2C), Word::rom(0x1F), UNDEF, UNDEF});
    CHECK(spec.rom[0x23] == Quad{PAIR_T, fix('o'), NIL, UNDEF});
    CHECK(spec.rom[0x2B] == Quad{PAIR_T, fix('n'), NIL, UNDEF});

    const auto notes = read_notes(r, ph[1]).value();
    CHECK(*notes.devices == std::vector<std::int32_t>{0});
    const auto syms = read_static_symbols(r, h).value();
    CHECK(syms.nearest(0x2e0)->name == "examples.hello::boot");
    CHECK(syms.nearest(0x2e0)->offset == 0xc0);
}

TEST_CASE("the hello image with an empty devices note", "[elf][golden]") {
    const auto file = write_image(test::hello_image(false));
    const ByteReader r{file};
    const auto ph = read_program_headers(r, read_header(r).value()).value();
    const auto notes = read_notes(r, ph[1]).value();
    REQUIRE(notes.devices.has_value());
    CHECK(notes.devices->empty());
}
