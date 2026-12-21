// Unloading shared objects (addendum A §10.2): the collector marks the files
// that RAM points into, and the loader unloads the others that no file
// needs.
#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/hello_image.hpp"
#include "support/hello_so.hpp"
#include "support/protocol_lib.hpp"
#include "support/shared_objects.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

struct Os {
    std::ostringstream out;
    Machine m;
    std::filesystem::path dir;
    Loader l;

    explicit Os(const std::string& name)
        : dir{test::so_dir(name)}, l{m, LoadOptions{.lib_path = {dir}}} {
        m.install_device(0, std::make_unique<devices::DebugDevice>(out));
        test::put(dir / "examples.cell.so", elf::write_shared_object(test::protocol_library()));
    }
};

const std::string CELLS = "(+536870912 +536870913 +536870914)\n";

}  // namespace

TEST_CASE("a ROM pointer in an actor's behavior marks its file", "[loader][os][unload]") {
    Os os{"unload-mark"};
    REQUIRE(os.l.load_program(elf::write_shared_object(test::protocol_user()), "user"));
    REQUIRE(os.l.load_map().size() == 2);  // the library, then the program
    REQUIRE(os.m.rom_ranges().size() == 2);
    // The bootstrap actor, whose behavior is the program's entry, waits in
    // the event queue; nothing points into the library.
    os.m.gc_collect();
    CHECK(os.l.marked(1));
    CHECK_FALSE(os.l.marked(0));
}

TEST_CASE("a needed library stays while its program does", "[loader][os][unload]") {
    Os os{"unload-needed"};
    REQUIRE(os.l.load_program(elf::write_shared_object(test::protocol_user()), "user"));
    os.m.gc_collect();
    CHECK_FALSE(os.l.marked(0));
    CHECK(os.l.load_map().size() == 2);
    CHECK(os.l.module_file("examples.cell") == "examples.cell");
}

TEST_CASE("files are unloaded after the last actor", "[loader][os][unload]") {
    Os os{"unload-last"};
    REQUIRE(os.l.load_program(elf::write_shared_object(test::protocol_user()), "user"));
    const auto files = os.l.load_map();
    CHECK(os.m.run_loop(0) == fix(E_OK));  // collects when idle
    CHECK(os.out.str() == CELLS);
    CHECK(os.l.load_map().empty());
    CHECK(os.m.rom_ranges().empty());
    for (const auto& f : files) {
        for (Raw q = f.base; q < f.base + f.quads; ++q) {
            CHECK(os.l.rom_allocator().is_free(q));
            CHECK((q >= os.m.rom().size() || os.m.rom()[q] == Quad{UNDEF, UNDEF, UNDEF, UNDEF}));
        }
    }
    CHECK_FALSE(os.l.module_file("examples.cell"));
    CHECK_FALSE(os.l.exported("examples.cell::Cell#tags"));
    // The tag block stays.
    REQUIRE(os.l.tag_blocks().size() == 1);
    CHECK(os.l.tag_blocks().begin()->first == PLACED_TAGS_BASE);
}

TEST_CASE("atoms stay when the file that caused them is unloaded", "[loader][os][unload]") {
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m};
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so()), "examples.hello"));
    const Word hello = l.atom("#hello").value();
    const Word symbol_t = l.symbol_t().value();
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(l.load_map().empty());
    CHECK(l.atom("#hello") == hello);
    CHECK(m.rom()[hello.ofs()][T] == symbol_t);
    CHECK_FALSE(l.rom_allocator().is_free(hello.ofs()));
    // Loaded again, the program meets the same atom.
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so()), "examples.hello"));
    CHECK(l.atom("#hello") == hello);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n#hello\n");
}

TEST_CASE("a chain of libraries goes in one collection", "[loader][os][unload]") {
    const auto dir = test::so_dir("unload-chain");
    test::put(dir / "a.so", elf::write_shared_object(test::library("a", 3)));
    test::put(dir / "b.so", elf::write_shared_object(test::library("b", 2, {"a"})));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    REQUIRE(l.load_program(elf::write_shared_object(test::program(1, {"b"})), "p"));
    REQUIRE(l.load_map().size() == 3);
    const auto before = m.gc_count();
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(m.gc_count() == before + 1);
    CHECK(l.load_map().empty());
    CHECK(l.rom_allocator().largest_free() == m.config().rom_max - ROM_BASE_OFS);
}

TEST_CASE("a static image is never unloaded", "[loader][unload]") {
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m};
    REQUIRE(l.load_image(elf::write_image(test::hello_image())));
    const std::vector<Quad> rom{m.rom().begin(), m.rom().end()};
    CHECK(m.run_loop(0) == fix(E_OK));
    m.gc_collect();
    CHECK(l.load_map().size() == 1);
    CHECK(std::vector<Quad>{m.rom().begin(), m.rom().end()} == rom);
}

TEST_CASE("ROM loaded again never runs stale decoded instructions", "[loader][os][unload]") {
    Config c;
    c.decoded_cache = true;
    std::ostringstream out;
    Machine m{c};
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader l{m};
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so()), "examples.hello"));
    const Raw base = l.load_map()[0].base;
    const Word entry = l.load_map()[0].entry;
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n");
    REQUIRE(l.load_map().empty());
    CHECK_FALSE(m.decoded_at(entry.ofs()));

    // Other code at the same base: `end commit` only.
    int aborts = 0;
    m.set_audit_fn([&](const Audit&) { ++aborts; });
    REQUIRE(l.load_program(elf::write_shared_object(test::program(13)), "other"));
    REQUIRE(l.load_map()[0].base == base);
    REQUIRE(l.load_map()[0].entry == entry);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n");
    CHECK(aborts == 0);
}

TEST_CASE("a library loaded again runs the same, with its tags", "[loader][os][unload]") {
    Os os{"unload-reload"};
    const auto user = elf::write_shared_object(test::protocol_user());
    REQUIRE(os.l.load_program(user, "user"));
    const Raw lib_base = os.l.load_map()[0].base;
    CHECK(os.m.run_loop(0) == fix(E_OK));
    REQUIRE(os.l.load_map().empty());

    // Something else takes the library's old range first, so that it is
    // relocated for another base.
    REQUIRE(os.l.load_program(elf::write_shared_object(test::program(4)), "filler"));
    REQUIRE(os.l.load_map()[0].base == lib_base);
    REQUIRE(os.l.load_program(user, "user"));
    REQUIRE(os.l.load_map().size() == 3);
    CHECK(os.l.load_map()[1].name == "examples.cell");
    CHECK(os.l.load_map()[1].base != lib_base);
    CHECK(os.l.load_map()[1].tags.at("examples.cell::Cell#tags") == PLACED_TAGS_BASE);
    CHECK(os.l.tag_blocks().size() == 1);
    CHECK(os.m.run_loop(0) == fix(E_OK));
    CHECK(os.out.str() == CELLS + CELLS);
    CHECK(os.l.load_map().empty());
}
