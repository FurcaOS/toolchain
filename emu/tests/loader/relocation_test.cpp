// Operating-system mode: relocation and validation (design §6.3 steps 8, 9).
#include <catch2/catch_test_macros.hpp>

#include "support/shared_objects.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;
namespace fs = std::filesystem;

namespace {

bool has(const LoadError& e, const std::string& s) {
    INFO(e.message);
    return e.message.find(s) != std::string::npos;
}

const Word END = fix(static_cast<Num>(Op::end));
const Word PUSH = fix(static_cast<Num>(Op::push));

elf::SymbolSpec import(const std::string& name) {
    return elf::SymbolSpec{.name = name, .type = elf::STT_NOTYPE, .shndx = elf::SHN_UNDEF};
}

// A library exporting `lib::f` at q1, `lib::k` = +42 and the block `lib::P#tags` of 3.
elf::DynamicSpec lib() {
    auto s = test::library("lib", 2);
    s.dynsyms.push_back(elf::SymbolSpec{.name = "lib::f", .value = 32, .size = 32});
    s.dynsyms.push_back(elf::SymbolSpec{
        .name = "lib::k", .value = fix(42).raw, .type = elf::STT_OBJECT, .shndx = elf::SHN_ABS});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "lib::P#tags",
                                        .size = 3,
                                        .type = elf::STT_UFORK_TAGS,
                                        .shndx = elf::SHN_UFORK_TAGS});
    return s;
}

// A program of `push` quads whose Y fields `rela` relocates.
elf::DynamicSpec user(std::vector<elf::SymbolSpec> syms, std::vector<elf::RelaSpec> rela) {
    auto s = test::program(1, {"lib"});
    s.rom.assign(rela.size() + 1, Quad{INSTR_T, END, fix(1), UNDEF});
    for (std::size_t i = 0; i < rela.size(); ++i) {
        s.rom[i] = Quad{INSTR_T, PUSH, Word::from_raw(0), Word::rom(i + 1)};
        s.relative.push_back(i * 32 + 24);  // Z
    }
    s.dynsyms = std::move(syms);
    s.rela = std::move(rela);
    return s;
}

struct Rig {
    fs::path dir;
    Machine m;
    Loader l;
    explicit Rig(const std::string& name)
        : dir{test::so_dir(name)}, l{m, LoadOptions{.lib_path = {dir}}} {
        test::put(dir / "lib.so", elf::write_shared_object(lib()));
    }
    std::expected<void, LoadError> load(const elf::DynamicSpec& s) {
        return l.load_program(elf::write_shared_object(s), "user");
    }
};

}  // namespace

TEST_CASE("relative words get the base", "[loader][os][reloc]") {
    Machine m;
    Loader l{m};
    auto s = test::program(3);
    s.rom[0][Z] = Word::rom(1);
    s.rom[1][Z] = Word::rom(2);
    s.rom[2][Y] = Word::rom(0);
    s.relative = {0x18, 0x38, 0x50};
    REQUIRE(l.load_program(elf::write_shared_object(s), "p"));
    CHECK(m.rom()[16][Z] == Word::rom(17));
    CHECK(m.rom()[17][Z] == Word::rom(18));
    CHECK(m.rom()[18][Y] == Word::rom(16));
    CHECK(m.rom()[18][Z] == UNDEF);  // not relocated: a reserved quad
}

TEST_CASE("values and tags resolve against the machine", "[loader][os][reloc]") {
    Rig r{"reloc-ok"};
    const auto s =
        user({import("lib::f"), import("lib::k"), import("lib::P#tags")},
             {{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 1, .addend = 0},
              {.offset = 0x30, .type = elf::R_UFORK_VALUE64, .symbol = 2, .addend = 0},
              {.offset = 0x50, .type = elf::R_UFORK_TAG64, .symbol = 3, .addend = 2},
              {.offset = 0x70, .type = elf::R_UFORK_VALUE64, .symbol = 1, .addend = -32},
              {.offset = 0x90, .type = elf::R_UFORK_RELATIVE64, .symbol = 0, .addend = 64}});
    REQUIRE(r.load(s));
    const Raw lib_base = r.l.load_map()[0].base;
    const Raw b = r.l.load_map()[1].base;
    CHECK(r.m.rom()[b + 0][Y] == Word::rom(lib_base + 1));
    CHECK(r.m.rom()[b + 1][Y] == fix(42));
    CHECK(r.m.rom()[b + 2][Y] == fix(PLACED_TAGS_BASE + 2));
    CHECK(r.m.rom()[b + 3][Y] == Word::rom(lib_base));
    CHECK(r.m.rom()[b + 4][Y] == Word::rom(b + 2));
    CHECK(r.m.rom()[b + 0][Z] == Word::rom(b + 1));
}

TEST_CASE("an unsupported relocation names its type and offset", "[loader][os][reloc]") {
    Rig r{"reloc-type"};
    const auto e = r.load(
        user({import("lib::f")}, {{.offset = 0x10, .type = elf::R_UFORK_VALUE32, .symbol = 1}}));
    REQUIRE_FALSE(e);
    CHECK(e.error().kind == LoadErrorKind::relocation);
    CHECK(has(e.error(), "R_UFORK_VALUE32 at 0x10 is not supported"));
}

TEST_CASE("an undefined symbol is named", "[loader][os][reloc]") {
    Rig r{"reloc-undef"};
    const auto e = r.load(user({import("examples.cell::Cell")},
                               {{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 1}}));
    REQUIRE_FALSE(e);
    CHECK(e.error().kind == LoadErrorKind::symbol);
    CHECK(has(e.error(), "undefined symbol examples.cell::Cell"));
}

TEST_CASE("symbols of the wrong kind are refused", "[loader][os][reloc]") {
    Rig r{"reloc-kind"};
    CHECK(has(r.load(user({import("lib::f")},
                          {{.offset = 0x10, .type = elf::R_UFORK_TAG64, .symbol = 1}}))
                  .error(),
              "lib::f, which is not a tag block"));
    CHECK(has(r.load(user({import("lib::P#tags")},
                          {{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 1}}))
                  .error(),
              "lib::P#tags, a tag block, not a value"));
    CHECK(
        has(r.load(user({import("lib::f")},
                        {{.offset = 0x10, .type = elf::R_UFORK_VALUE64, .symbol = 1, .addend = 3}}))
                .error(),
            "bad addend"));
    CHECK(has(r.load(user({import("lib::f")},
                          {{.offset = 0x11, .type = elf::R_UFORK_VALUE64, .symbol = 1}}))
                  .error(),
              "is not a word of the ROM segment"));
}

TEST_CASE("a dangling pointer is refused after relocation", "[loader][os][reloc]") {
    Machine m;
    Loader l{m};
    auto s = test::program(3);
    s.rom[0][Z] = Word::rom(5);  // past the file's three quads
    s.relative = {0x18};
    const auto e = l.load_program(elf::write_shared_object(s), "p");
    REQUIRE_FALSE(e);
    CHECK(e.error().kind == LoadErrorKind::word);
    CHECK(has(e.error(), "p: quad 0 (^10) field Z points to ^15, which is not loaded ROM"));
}

TEST_CASE("RAM pointers and capabilities are refused", "[loader][os][reloc]") {
    Machine m;
    Loader l{m};
    auto s = test::program(1);
    s.rom[0][Y] = Word::ram(20);
    CHECK(
        has(l.load_program(elf::write_shared_object(s), "p").error(), "field Y is a RAM pointer"));
    s.rom[0][Y] = Word::cap(20);
    CHECK(has(l.load_program(elf::write_shared_object(s), "p").error(), "field Y is a capability"));
}
