#include <catch2/catch_test_macros.hpp>

#include "support/dyn_builder.hpp"
#include "ufork/elf/dynamic.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

std::expected<Dynamic, LoadError> read(const test::DynFile& f) {
    const ByteReader r{f.file.span()};
    const auto h = read_header(r).value();
    return read_dynamic(r, read_program_headers(r, h).value());
}

// A builder with a string table holding "libcell" and "cell".
test::DynBuilder with_strings() {
    test::DynBuilder b;
    const auto strtab = b.here();
    b.tables.u8(0);
    b.tables.str("examples.cell");
    b.tables.u8(0);
    b.tables.str("app");
    b.tables.u8(0);
    b.dynamic = {{DT_STRTAB, strtab}, {DT_STRSZ, b.tables.size()}};
    return b;
}

}  // namespace

TEST_CASE("dynamic entries, flags and needed libraries", "[elf][dynamic]") {
    auto b = with_strings();
    b.dynamic.emplace_back(DT_NEEDED, 1);
    b.dynamic.emplace_back(DT_SONAME, 15);
    b.dynamic.emplace_back(DT_FLAGS, DF_BIND_NOW | DF_TEXTREL);
    b.dynamic.emplace_back(DT_FLAGS_1, DF_1_NOW | DF_1_PIE);
    const auto d = read(b.build());
    REQUIRE(d.has_value());
    CHECK(d->needed == std::vector<std::string>{"examples.cell"});
    CHECK(d->soname == "app");
    CHECK(d->is_program());
    CHECK(d->flags == (DF_BIND_NOW | DF_TEXTREL));
    CHECK(d->entries.size() == 6);
    CHECK(d->strtab.present);
}

TEST_CASE("a table maps to its file offset", "[elf][dynamic]") {
    auto b = with_strings();
    const auto rela = b.here();
    b.tables.zeros(48);
    b.dynamic.emplace_back(DT_RELA, rela);
    b.dynamic.emplace_back(DT_RELASZ, 48);
    const auto f = b.build();
    const auto d = read(f);
    REQUIRE(d.has_value());
    CHECK(d->rela.present);
    CHECK(d->rela.addr == rela);
    CHECK(d->rela.size == 48);
    CHECK(d->rela.file_offset == f.tables_offset + (rela - f.tables_vaddr));
    CHECK_FALSE(d->relr.present);
}

TEST_CASE("DT_RELA past the end of its segment", "[elf][dynamic]") {
    auto b = with_strings();
    b.dynamic.emplace_back(DT_RELA, b.here() + 0x1000);
    b.dynamic.emplace_back(DT_RELASZ, 24);
    const auto d = read(b.build());
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().kind == LoadErrorKind::dynamic);
    CHECK(d.error().message.find("DT_RELA") != std::string::npos);
}

TEST_CASE("a table that points into ROM", "[elf][dynamic]") {
    auto b = with_strings();
    b.dynamic.emplace_back(DT_RELR, 0);
    b.dynamic.emplace_back(DT_RELRSZ, 8);
    const auto d = read(b.build());
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().message.find("DT_RELR") != std::string::npos);
}

TEST_CASE("a dynamic section without DT_NULL", "[elf][dynamic]") {
    auto b = with_strings();
    auto f = b.build();
    f.file.bytes.resize(f.file.size() - 16);
    const ByteReader r{f.file.span()};
    const auto h = read_header(r).value();
    auto ph = read_program_headers(r, h);
    // The program header still covers the removed DT_NULL entry.
    REQUIRE_FALSE(ph.has_value());
}

TEST_CASE("a DT_NEEDED name outside the string table", "[elf][dynamic]") {
    auto b = with_strings();
    b.dynamic.emplace_back(DT_NEEDED, 400);
    const auto d = read(b.build());
    REQUIRE_FALSE(d.has_value());
    CHECK(d.error().message.find("DT_NEEDED") != std::string::npos);
}
