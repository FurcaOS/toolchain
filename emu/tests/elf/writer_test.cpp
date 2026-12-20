#include <catch2/catch_test_macros.hpp>

#include "ufork/elf/notes.hpp"
#include "ufork/elf/symbols.hpp"
#include "ufork/elf/writer.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

ImageSpec small_image() {
    ImageSpec spec;
    spec.rom.resize(17, Quad{UNDEF, UNDEF, UNDEF, UNDEF});
    spec.rom[16] = Quad{INSTR_T, fix(15), fix(1), UNDEF};  // end commit
    spec.devices = std::vector<std::int32_t>{0, 1};
    return spec;
}

}  // namespace

TEST_CASE("the reader accepts a written image", "[elf][writer]") {
    const auto bytes = write_image(small_image());
    const ByteReader r{bytes};
    const auto h = read_header(r);
    REQUIRE(h.has_value());
    CHECK(h->type == ET_EXEC);
    CHECK(h->entry == 0x200);
    const auto ph = read_program_headers(r, *h).value();
    REQUIRE(ph.size() == 2);
    CHECK(ph[0].type == PT_LOAD);
    CHECK(ph[0].offset == 0xc0);
    CHECK(ph[0].filesz == 17 * 32);
    CHECK(ph[1].type == PT_NOTE);
    CHECK(ph[1].offset == 0xc0 + 17 * 32);
    const auto notes = read_notes(r, ph[1]).value();
    CHECK(notes.build_id->size() == 32);
    CHECK(notes.target->machine == MACHINE_OS);
    CHECK(*notes.devices == std::vector<std::int32_t>{0, 1});
    CHECK(read_static_symbols(r, *h).value().empty());

    // The entry quad, word by word.
    const auto entry = r.range(ph[0].offset + 16 * 32, 32, "entry").value();
    CHECK(ByteReader::load_le<std::uint64_t>(entry) == 0xB);
    CHECK(ByteReader::load_le<std::uint64_t>(entry.subspan(8)) == 0x800000000000000F);
}

TEST_CASE("a written image with .symtab", "[elf][writer]") {
    auto spec = small_image();
    spec.symbols.push_back(SymbolSpec{.name = "m::boot", .value = 0x200, .size = 0x20});
    const auto bytes = write_image(spec);
    const ByteReader r{bytes};
    const auto h = read_header(r).value();
    CHECK(h.shnum == 5);
    const auto map = read_static_symbols(r, h).value();
    REQUIRE_FALSE(map.empty());
    CHECK(map.nearest(0x210)->name == "m::boot");
    CHECK(map.nearest(0x210)->offset == 0x10);
}

TEST_CASE("the stand-in build id depends on the ROM", "[elf][writer]") {
    auto a = small_image();
    auto b = small_image();
    b.rom[16][Y] = fix(-1);
    const auto bytes_a = write_image(a);
    const auto bytes_b = write_image(b);
    const ByteReader ra{bytes_a};
    const ByteReader rb{bytes_b};
    const auto na = read_notes(ra, read_program_headers(ra, read_header(ra).value()).value()[1]);
    const auto nb = read_notes(rb, read_program_headers(rb, read_header(rb).value()).value()[1]);
    CHECK(*na->build_id != *nb->build_id);
}
