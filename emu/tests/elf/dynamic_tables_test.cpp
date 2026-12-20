#include <catch2/catch_test_macros.hpp>

#include "support/dyn_builder.hpp"
#include "ufork/elf/dynamic.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

std::expected<Dynamic, LoadError> read_all(const test::DynFile& f) {
    const ByteReader r{f.file.span()};
    const auto h = read_header(r).value();
    auto d = read_dynamic(r, read_program_headers(r, h).value());
    if (!d) return d;
    if (auto t = read_dynamic_tables(r, *d); !t) return std::unexpected(t.error());
    return d;
}

// A library-using program: strings, .dynsym with two atoms and an import,
// a hash table, .rela.dyn, .relr.dyn and the Furca tables.
test::DynBuilder sample() {
    test::DynBuilder b;
    b.rom_quads = 13;
    const auto strtab = b.here();
    b.tables.u8(0);
    b.tables.str("#hello");  // 1
    b.tables.u8(0);
    b.tables.str("#pattern");  // 8
    b.tables.u8(0);
    b.tables.str("examples.cell");  // 17
    b.tables.u8(0);
    b.tables.str("examples.cell::Cell");  // 31
    b.tables.u8(0);
    const auto strsz = b.tables.size();
    b.tables.align(8);
    const auto symtab = b.here();
    b.tables.zeros(24);
    test::dynsym(b.tables, 1, STB_GLOBAL, STT_UFORK_ATOM, SHN_UNDEF, 0);
    test::dynsym(b.tables, 8, STB_GLOBAL, STT_UFORK_ATOM, SHN_UNDEF, 0);
    test::dynsym(b.tables, 31, STB_GLOBAL, STT_NOTYPE, SHN_UNDEF, 0);
    const auto hash = b.here();
    b.tables.u32(1);  // nbucket
    b.tables.u32(4);  // nchain
    b.tables.zeros(4 * 5);
    const auto rela = b.here();
    b.tables.u64(0x110);
    b.tables.u64((std::uint64_t{1} << 32) | R_UFORK_VALUE64);
    b.tables.u64(0);
    b.tables.u64(0x188);
    b.tables.u64((std::uint64_t{2} << 32) | R_UFORK_VALUE64);
    b.tables.u64(0);
    const auto relr = b.here();
    b.tables.u64(0x18);
    b.tables.u64(0x0000811101991111);
    const auto modules = b.here();
    test::ByteBuffer m;
    test::uleb(m, 1);
    test::fstr(m, "examples.hello");
    m.zeros(32);
    m.u8(0);
    b.tables.append(m.span());
    const auto needed = b.here();
    test::ByteBuffer n;
    test::uleb(n, 1);
    test::fstr(n, "examples.cell");
    test::uleb(n, 0);
    n.zeros(31);
    n.u8(0x5a);
    b.tables.append(n.span());
    b.dynamic = {
        {DT_NEEDED, 17},
        {DT_HASH, hash},
        {DT_SYMTAB, symtab},
        {DT_STRTAB, strtab},
        {DT_STRSZ, strsz},
        {DT_SYMENT, 24},
        {DT_RELA, rela},
        {DT_RELASZ, 48},
        {DT_RELAENT, 24},
        {DT_RELR, relr},
        {DT_RELRSZ, 16},
        {DT_RELRENT, 8},
        {DT_FLAGS, DF_BIND_NOW | DF_TEXTREL},
        {DT_FLAGS_1, DF_1_NOW | DF_1_PIE},
        {DT_UFORK_MODULES, modules},
        {DT_UFORK_MODULESSZ, m.size()},
        {DT_UFORK_NEEDED, needed},
        {DT_UFORK_NEEDEDSZ, n.size()},
    };
    return b;
}

}  // namespace

TEST_CASE("the dynamic tables of a program", "[elf][dynamic]") {
    const auto d = read_all(sample().build());
    REQUIRE(d.has_value());
    REQUIRE(d->symbols.size() == 3);
    CHECK(d->symbols[0].name == "#hello");
    CHECK(d->symbols[0].type == STT_UFORK_ATOM);
    CHECK(d->symbols[1].name == "#pattern");
    CHECK(d->symbols[2].name == "examples.cell::Cell");
    CHECK(d->symbols[2].shndx == SHN_UNDEF);

    REQUIRE(d->relocations.size() == 2);
    CHECK(d->relocations[0].offset == 0x110);
    CHECK(d->relocations[0].type == R_UFORK_VALUE64);
    CHECK(d->relocations[0].symbol == 1);
    CHECK(d->relocations[1].offset == 0x188);
    CHECK(d->relocations[1].symbol == 2);

    CHECK(d->relr_entries == std::vector<std::uint64_t>{0x18, 0x0000811101991111});

    REQUIRE(d->module_entries.size() == 1);
    CHECK(d->module_entries[0].name == "examples.hello");
    CHECK_FALSE(d->module_entries[0].exported);

    REQUIRE(d->needed_entries.size() == 1);
    CHECK(d->needed_entries[0].name == "examples.cell");
    CHECK(d->needed_entries[0].library == 0);
    CHECK(d->needed_entries[0].interface[31] == std::byte{0x5a});
    CHECK(d->is_program());
}

TEST_CASE("a relocation of a symbol that .dynsym lacks", "[elf][dynamic]") {
    const auto f0 = sample().build();
    const ByteReader r0{f0.file.span()};
    auto d0 = read_dynamic(r0, read_program_headers(r0, read_header(r0).value()).value()).value();
    auto f = f0;
    f.file.set_u64(d0.rela.file_offset + 8, (std::uint64_t{9} << 32) | R_UFORK_VALUE64);
    const auto d = read_all(f);
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().message.find("symbol") != std::string::npos);
}

TEST_CASE("a truncated module table", "[elf][dynamic]") {
    auto b = sample();
    for (auto& [tag, val] : b.dynamic) {
        if (tag == DT_UFORK_MODULESSZ) val -= 10;
    }
    const auto d = read_all(b.build());
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().message.find(".furca.modules") != std::string::npos);
}

TEST_CASE("a hash table that claims more symbols than fit", "[elf][dynamic]") {
    auto b = sample();
    const auto f0 = b.build();
    const ByteReader r0{f0.file.span()};
    auto d0 = read_dynamic(r0, read_program_headers(r0, read_header(r0).value()).value()).value();
    auto f = f0;
    f.file.set_u32(d0.hash.file_offset + 4, 100000);
    const auto d = read_all(f);
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().kind == LoadErrorKind::dynamic);
}
