// Operating-system mode: a failed call changes nothing (design §6.3).
#include <catch2/catch_test_macros.hpp>

#include "support/shared_objects.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;
namespace fs = std::filesystem;

namespace {

// A library with a module, an export, a tag block and an atom.
elf::DynamicSpec cell() {
    auto s = test::library("examples.cell", 3);
    s.modules.push_back(elf::ModuleSpec{.name = "examples.cell", .exported = true});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "examples.cell::new", .value = 32, .size = 32});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "examples.cell::Cell#tags",
                                        .size = 2,
                                        .type = elf::STT_UFORK_TAGS,
                                        .shndx = elf::SHN_UFORK_TAGS});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#cell", .type = elf::STT_UFORK_ATOM});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#:symbol_t", .type = elf::STT_UFORK_ATOM});
    s.rela.push_back(elf::RelaSpec{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 3});
    return s;
}

// A program whose last relocation names a symbol nothing defines.
elf::DynamicSpec broken_user() {
    auto s = test::program(2, {"examples.cell"});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "examples.cell::new", .type = elf::STT_NOTYPE});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#user", .type = elf::STT_UFORK_ATOM});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "examples.cell::gone", .type = elf::STT_NOTYPE});
    s.rela.push_back(elf::RelaSpec{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 1});
    s.rela.push_back(elf::RelaSpec{.offset = 0x30, .type = elf::R_UFORK_VALUE64, .symbol = 3});
    return s;
}

}  // namespace

TEST_CASE("a failure in the last relocation changes nothing", "[loader][os][undo]") {
    const fs::path dir = test::so_dir("undo");
    test::put(dir / "examples.cell.so", elf::write_shared_object(cell()));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    // Something in the machine already, which must stay.
    REQUIRE(l.make_atom("#hello"));
    const std::vector<Quad> rom(m.rom().begin(), m.rom().end());
    const auto extents = l.rom_allocator().extents();
    const auto symbol_t = l.symbol_t();

    const auto r = l.load_program(elf::write_shared_object(broken_user()), "user");
    REQUIRE_FALSE(r);
    CHECK(r.error().message.find("undefined symbol examples.cell::gone") != std::string::npos);

    CHECK(l.load_map().empty());
    CHECK(std::vector<Quad>(m.rom().begin(), m.rom().end()) == rom);
    CHECK(l.rom_allocator().extents() == extents);
    CHECK(l.tag_blocks().empty());
    CHECK(l.symbol_t() == symbol_t);
    CHECK(l.atom("#hello"));
    CHECK_FALSE(l.atom("#cell"));
    CHECK_FALSE(l.atom("#user"));
    CHECK_FALSE(l.exported("examples.cell::new"));
    CHECK_FALSE(l.module_file("examples.cell"));

    // The library loads again as if the call never happened.
    auto fixed = broken_user();
    fixed.rela.pop_back();
    REQUIRE(l.load_program(elf::write_shared_object(fixed), "user"));
    CHECK(l.load_map().size() == 2);
    CHECK(l.module_file("examples.cell") == "examples.cell");
    CHECK(l.tag_blocks().begin()->first == PLACED_TAGS_BASE);
}

TEST_CASE("a failure undoes the atoms and #:symbol_t it made", "[loader][os][undo]") {
    Machine m;
    Loader l{m};
    auto s = test::program(1);
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#a", .type = elf::STT_UFORK_ATOM});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "x::y", .type = elf::STT_NOTYPE});
    s.rela.push_back(elf::RelaSpec{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 2});
    REQUIRE_FALSE(l.load_program(elf::write_shared_object(s), "p"));
    CHECK_FALSE(l.symbol_t());
    CHECK_FALSE(l.atom("#a"));
    CHECK(m.rom_size() == ROM_BASE_OFS);
    CHECK(l.rom_allocator().extents().size() == 1);
}
