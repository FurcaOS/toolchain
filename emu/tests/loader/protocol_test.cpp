// A program that uses the protocol of a library gets its placed tags.
#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/protocol_lib.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

TEST_CASE("a program gets the tags 2^29 to 2^29 + 2 of a library's protocol",
          "[loader][os][protocol]") {
    const auto dir = test::so_dir("protocol");
    test::put(dir / "examples.cell.so", elf::write_shared_object(test::protocol_library()));
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    REQUIRE(l.load_program(elf::write_shared_object(test::protocol_user()), "user"));

    const auto& map = l.load_map();
    REQUIRE(map.size() == 2);
    CHECK(map[0].tags.at("examples.cell::Cell#tags") == PLACED_TAGS_BASE);
    const Raw b = map[1].base;
    CHECK(m.rom()[b + 3][Y] == fix(PLACED_TAGS_BASE));
    CHECK(m.rom()[b + 2][Y] == fix(PLACED_TAGS_BASE + 1));
    CHECK(m.rom()[b + 1][Y] == fix(PLACED_TAGS_BASE + 2));

    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "(+536870912 +536870913 +536870914)\n");
}
