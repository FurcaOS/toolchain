// Operating-system mode: tag blocks and atoms (design §6.3 steps 6 and 7).
#include <catch2/catch_test_macros.hpp>

#include "support/shared_objects.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

bool has(const LoadError& e, const std::string& s) {
    INFO(e.message);
    return e.message.find(s) != std::string::npos;
}

elf::SymbolSpec placed(const std::string& name, std::uint64_t size) {
    return elf::SymbolSpec{.name = name,
                           .value = 0,
                           .size = size,
                           .bind = elf::STB_GLOBAL,
                           .type = elf::STT_UFORK_TAGS,
                           .shndx = elf::SHN_UFORK_TAGS};
}

elf::SymbolSpec fixed(const std::string& name, std::int64_t base, std::uint64_t size) {
    return elf::SymbolSpec{.name = name,
                           .value = static_cast<std::uint64_t>(base),
                           .size = size,
                           .bind = elf::STB_GLOBAL,
                           .type = elf::STT_UFORK_TAGS,
                           .shndx = elf::SHN_ABS};
}

elf::SymbolSpec atom(const std::string& name) {
    return elf::SymbolSpec{.name = name,
                           .value = 0,
                           .size = 0,
                           .bind = elf::STB_GLOBAL,
                           .type = elf::STT_UFORK_ATOM,
                           .shndx = elf::SHN_UNDEF};
}

std::vector<std::byte> program_with(std::vector<elf::SymbolSpec> syms, std::size_t quads = 1) {
    auto s = test::program(quads);
    s.dynsyms = std::move(syms);
    s.rom.back()[X] = fix(static_cast<Num>(quads));  // distinct build ids
    return elf::write_shared_object(s);
}

}  // namespace

TEST_CASE("placed tag blocks start at 2^29", "[loader][os][tags]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(program_with({placed("a::P#tags", 3)}, 1), "a"));
    REQUIRE(l.load_program(program_with({placed("b::Q#tags", 2), placed("b::R#tags", 1)}, 2), "b"));
    CHECK(l.load_map()[0].tags.at("a::P#tags") == PLACED_TAGS_BASE);
    CHECK(l.load_map()[1].tags.at("b::Q#tags") == PLACED_TAGS_BASE + 3);
    CHECK(l.load_map()[1].tags.at("b::R#tags") == PLACED_TAGS_BASE + 5);
    CHECK(l.tag_blocks().size() == 3);
}

TEST_CASE("fixed tag blocks keep their base", "[loader][os][tags]") {
    Machine m;
    Loader l{m};
    REQUIRE(
        l.load_program(program_with({fixed("a::P#tags", 100, 5), placed("a::Q#tags", 2)}), "a"));
    CHECK(l.load_map()[0].tags.at("a::P#tags") == 100);
    CHECK(l.load_map()[0].tags.at("a::Q#tags") == PLACED_TAGS_BASE);
    CHECK(l.tag_blocks().at(100).fixed);
}

TEST_CASE("an overlapping fixed block names both blocks", "[loader][os][tags]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(program_with({fixed("a::P#tags", 100, 5)}, 1), "a"));
    const auto r = l.load_program(program_with({fixed("b::Q#tags", 103, 4)}, 2), "b");
    REQUIRE_FALSE(r);
    CHECK(r.error().kind == LoadErrorKind::tags);
    CHECK(has(r.error(), "b::Q#tags [103, 107) overlaps a::P#tags [100, 105) of a"));
    CHECK(l.load_program(program_with({fixed("c::R#tags", 105, 1)}, 3), "c"));
}

TEST_CASE("a fixed block may not reach 2^29", "[loader][os][tags]") {
    Machine m;
    Loader l{m};
    CHECK(has(
        l.load_program(program_with({fixed("a::P#tags", PLACED_TAGS_BASE - 1, 2)}), "a").error(),
        "reaches 2^29"));
}

TEST_CASE("atoms are made in the 64-bit form", "[loader][os][atoms]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(program_with({atom("#hello")}, 2), "p"));
    // The program at 16 and 17, #:symbol_t at 18, #hello from 19.
    REQUIRE(l.symbol_t());
    CHECK(*l.symbol_t() == Word::rom(18));
    CHECK(m.rom()[18] == Quad{TYPE_T, fix(1), UNDEF, UNDEF});
    const Word hello = l.atom("#hello").value();
    CHECK(hello == Word::rom(19));
    CHECK(m.rom()[19] == Quad{Word::rom(18), Word::rom(20), UNDEF, UNDEF});
    CHECK(m.rom()[20] == Quad{PAIR_T, fix('h'), Word::rom(21), UNDEF});
    CHECK(m.rom()[24] == Quad{PAIR_T, fix('o'), NIL, UNDEF});
    CHECK(format_value(m, hello) == "#hello");
}

TEST_CASE("an existing atom is reused", "[loader][os][atoms]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(program_with({atom("#hello")}, 1), "p"));
    const Raw free_before = l.rom_allocator().largest_free();
    REQUIRE(l.load_program(program_with({atom("#hello"), atom("#:symbol_t")}, 3), "q"));
    CHECK(l.rom_allocator().largest_free() == free_before - 3);  // only q's quads
    CHECK(l.load_map()[1].base == 24);
}

TEST_CASE("atoms with code points beyond ASCII", "[loader][os][atoms]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(program_with({atom("#h\xC3\xA9")}), "p"));
    const Word a = l.atom("#h\xC3\xA9").value();
    CHECK(m.rom()[a.ofs() + 2][X] == fix(0xE9));
    CHECK(format_value(m, a) == "#h\xC3\xA9");
}

TEST_CASE("a preset atom is made where asked", "[loader][os][atoms]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.make_atom("#hello", 0x420).value() == Word::rom(0x420));
    CHECK(l.make_atom("#hello").value() == Word::rom(0x420));
    CHECK_FALSE(l.rom_allocator().is_free(0x425));
    CHECK_FALSE(l.make_atom("#bad", 0x421));  // taken
    CHECK_FALSE(l.make_atom("nohash"));
}
