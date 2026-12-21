// The program of addendum A §12, loaded at ^1000 with #hello at ^0420.
#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/hello_so.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/elf/relr.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

const Word MSG = fix(static_cast<Num>(Op::msg));
const Word PUSH = fix(static_cast<Num>(Op::push));

}  // namespace

TEST_CASE("the example's relative relocations are the addendum's two entries",
          "[loader][os][golden]") {
    const auto s = test::hello_so();
    CHECK(s.relative.size() == 13);
    CHECK(elf::encode_relr(s.relative) == std::vector<std::uint64_t>{0x18, 0x0000811101991111});
    REQUIRE(s.rela.size() == 2);
    CHECK(s.rela[0].offset == 0x110);
    CHECK(s.rela[1].offset == 0x188);
}

TEST_CASE("the example program at ^1000", "[loader][os][golden]") {
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m, LoadOptions{.base_from = 0x1000}};
    REQUIRE(l.make_symbol_t(0x41F));
    REQUIRE(l.make_atom("#hello", 0x420).value() == Word::rom(0x420));
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so()), "examples.hello"));

    const LoadedFile& f = l.load_map().at(0);
    CHECK(f.base == 0x1000);
    CHECK(f.quads == 13);
    CHECK(f.entry == Word::rom(0x1000));
    CHECK(l.atom("#pattern") == Word::rom(0x100D));
    const auto rom = m.rom();
    CHECK(rom[0x1000] == Quad{INSTR_T, MSG, fix(0), Word::rom(0x1001)});
    CHECK(rom[0x1006] == Quad{INSTR_T, PUSH, Word::rom(0x100C), Word::rom(0x1007)});
    CHECK(rom[0x1008] == Quad{INSTR_T, PUSH, Word::rom(0x420), Word::rom(0x1009)});
    CHECK(rom[0x100C] == Quad{PAIR_T, Word::rom(0x100D), Word::rom(0x1006), UNDEF});

    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n");
}

TEST_CASE("the example aborts with its site when not granted the debug device",
          "[loader][os][golden]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    Loader l{m, LoadOptions{.base_from = 0x1000}};
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so(false)), "examples.hello"));
    // The site is read during the abort: the program is unloaded once the
    // machine is idle.
    std::vector<std::pair<Word, Word>> reasons;
    m.set_audit_fn([&](const Audit& a) { reasons.emplace_back(a.reason, m.cdr(a.reason)); });
    CHECK(m.run_loop(0) == fix(E_OK));
    REQUIRE(reasons.size() == 1);
    CHECK(reasons[0].first == Word::rom(0x100C));
    CHECK(reasons[0].second == Word::rom(0x1006));
    CHECK(l.load_map().empty());
}

TEST_CASE("every program instance gets its own bootstrap actor", "[loader][os][golden]") {
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m};
    const auto bytes = elf::write_shared_object(test::hello_so());
    REQUIRE(l.load_program(bytes, "a"));
    REQUIRE(l.load_program(bytes, "b"));
    CHECK(l.load_map().size() == 1);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n#hello\n");
}
