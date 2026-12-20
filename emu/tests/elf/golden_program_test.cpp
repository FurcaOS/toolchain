#include <catch2/catch_test_macros.hpp>

#include <array>

#include "support/hello_program.hpp"
#include "ufork/elf/dynamic.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/elf/relr.hpp"

using namespace ufork;
using namespace ufork::elf;

TEST_CASE("RELR encoding of the example offsets", "[elf][golden]") {
    const auto spec = test::hello_program();
    CHECK(encode_relr(spec.relative) == std::vector<std::uint64_t>{0x18, 0x0000811101991111});
    const auto back = decode_relr(encode_relr(spec.relative), 0).value();
    CHECK(back == spec.relative);
}

TEST_CASE("RELR encoding round-trips over long and sparse runs", "[elf][relr]") {
    std::vector<std::uint64_t> offsets;
    for (std::uint64_t i = 0; i < 200; ++i)
        offsets.push_back(0x1000 + i * 8);
    offsets.push_back(0x9000);
    offsets.push_back(0x9000 + 62 * 8 + 8);
    CHECK(decode_relr(encode_relr(offsets), 0).value() == offsets);
}

TEST_CASE("the dynamic program of addendum A §12", "[elf][golden]") {
    const auto file = write_shared_object(test::hello_program());
    const ByteReader r{file};
    const auto h = read_header(r).value();
    CHECK(h.type == ET_DYN);
    CHECK(h.entry == 0);
    const auto ph = read_program_headers(r, h).value();
    REQUIRE(ph.size() == 4);
    CHECK(ph[0].type == PT_LOAD);
    CHECK(ph[0].flags == (PF_R | PF_X));
    CHECK(ph[0].filesz == 0x1a0);
    CHECK(ph[1].type == PT_LOAD);
    CHECK(ph[1].vaddr == 0x1a0);
    CHECK(ph[2].type == PT_DYNAMIC);
    CHECK(ph[3].type == PT_NOTE);

    auto d = read_dynamic(r, ph).value();
    REQUIRE(read_dynamic_tables(r, d).has_value());
    const auto value = [&](std::int64_t tag) {
        for (const auto& [t, v] : d.entries) {
            if (t == tag) return v;
        }
        return ~std::uint64_t{0};
    };
    CHECK(value(DT_RELASZ) == 48);
    CHECK(value(DT_RELAENT) == 24);
    CHECK(value(DT_RELRSZ) == 16);
    CHECK(value(DT_RELRENT) == 8);
    CHECK(d.is_program());
    CHECK(d.needed.empty());
    CHECK(d.relr_entries == std::vector<std::uint64_t>{0x18, 0x0000811101991111});
    REQUIRE(d.relocations.size() == 2);
    CHECK(d.relocations[0].offset == 0x110);
    CHECK(d.relocations[0].type == R_UFORK_VALUE64);
    CHECK(d.symbols[d.relocations[0].symbol - 1].name == "#hello");
    CHECK(d.relocations[1].offset == 0x188);
    CHECK(d.symbols[d.relocations[1].symbol - 1].name == "#pattern");
    REQUIRE(d.module_entries.size() == 1);
    CHECK(d.module_entries[0].name == "examples.hello");
    CHECK(d.module_entries[0].interface == Hash{});

    const auto notes = read_notes(r, ph[3]).value();
    CHECK(notes.target->machine == MACHINE_OS);
    CHECK(notes.target->rom_capacity == 0);
    CHECK(*notes.devices == std::vector<std::int32_t>{0});

    // In the segment, the Z of q0 holds 1, the pointer to q1 relative to 0.
    CHECK(r.u64(ph[0].offset + 0x18, "z").value() == 1);
}
