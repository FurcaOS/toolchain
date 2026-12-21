// Unloading shared objects (addendum A §10.2): the collector marks the files
// that RAM points into.
#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/hello_so.hpp"
#include "support/protocol_lib.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

TEST_CASE("a ROM pointer in an actor's behavior marks its file", "[loader][os][unload]") {
    const auto dir = test::so_dir("unload-mark");
    test::put(dir / "examples.cell.so", elf::write_shared_object(test::protocol_library()));
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    REQUIRE(l.load_program(elf::write_shared_object(test::protocol_user()), "user"));
    REQUIRE(l.load_map().size() == 2);  // the library, then the program
    REQUIRE(m.rom_ranges().size() == 2);

    // The bootstrap actor, whose behavior is the program's entry, waits in
    // the event queue; nothing points into the library.
    m.gc_collect();
    CHECK(l.marked(1));
    CHECK_FALSE(l.marked(0));

    // After its run no actor of the program is left.
    CHECK(m.run_loop(0) == fix(E_OK));
    m.gc_collect();
    CHECK_FALSE(l.marked(1));
    CHECK_FALSE(l.marked(0));
}
