// Operating-system mode: checks, reuse and libraries (design §6.3 steps 1-3).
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

LoadError error_of(Loader& l, const elf::DynamicSpec& s, const std::string& name = "p") {
    const auto r = l.load_program(elf::write_shared_object(s), name);
    REQUIRE_FALSE(r);
    return r.error();
}

}  // namespace

TEST_CASE("a program without libraries is loaded at quad 16", "[loader][os]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(elf::write_shared_object(test::program(3)), "p"));
    REQUIRE(l.load_map().size() == 1);
    const LoadedFile& f = l.load_map()[0];
    CHECK(f.name == "p");
    CHECK(f.base == 16);
    CHECK(f.quads == 3);
    CHECK(f.is_program);
    CHECK_FALSE(f.is_static);
    CHECK(m.rom()[16] == test::commits(1)[0]);
    CHECK(l.file_at(Word::rom(18)) == &f);
}

TEST_CASE("a library given as a program is refused", "[loader][os]") {
    Machine m;
    Loader l{m};
    CHECK(has(error_of(l, test::library("examples.cell", 2)), "p is a library"));
}

TEST_CASE("an entry outside ROM is refused", "[loader][os]") {
    Machine m;
    Loader l{m};
    auto s = test::program(2);
    s.entry = 2 * 32;
    CHECK(has(error_of(l, s), "e_entry 0x40"));
    s.entry = 8;
    CHECK(has(error_of(l, s), "e_entry 0x8"));
}

TEST_CASE("a program for another machine is refused", "[loader][os]") {
    Machine m;
    Loader l{m};
    auto s = test::program(1);
    s.target.machine = 1;
    CHECK(has(error_of(l, s), "not 3 (Os)"));
}

TEST_CASE("a program's devices must be installed", "[loader][os]") {
    Machine m;
    Loader l{m};
    auto s = test::program(1);
    s.devices = std::vector<std::int32_t>{0};
    CHECK(has(error_of(l, s), "needs device 0"));
}

TEST_CASE("a static image and programs do not mix", "[loader][os]") {
    Machine m;
    Loader l{m};
    REQUIRE(l.load_program(elf::write_shared_object(test::program(1)), "p"));
    CHECK_FALSE(l.load_image(std::vector<std::byte>(64)));
}

TEST_CASE("a shared library is loaded once", "[loader][os]") {
    const fs::path dir = test::so_dir("shared");
    test::put(dir / "examples.cell.so",
              elf::write_shared_object(test::library("examples.cell", 4)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    auto p1 = test::program(2, {"examples.cell"});
    auto p2 = test::program(3, {"examples.cell"});
    REQUIRE(l.load_program(elf::write_shared_object(p1), "p1"));
    REQUIRE(l.load_program(elf::write_shared_object(p2), "p2"));
    const auto& map = l.load_map();
    REQUIRE(map.size() == 3);
    CHECK(map[0].name == "examples.cell");  // depth first: before the program
    CHECK(map[0].base == 16);
    CHECK(map[1].name == "p1");
    CHECK(map[1].base == 20);
    CHECK(map[2].name == "p2");
    CHECK(map[1].needed == std::vector<std::string>{"examples.cell"});
    CHECK(map[2].needed == std::vector<std::string>{"examples.cell"});
}

TEST_CASE("a second instance of a program shares its ROM", "[loader][os]") {
    Machine m;
    Loader l{m};
    const auto bytes = elf::write_shared_object(test::program(2));
    REQUIRE(l.load_program(bytes, "p"));
    REQUIRE(l.load_program(bytes, "p"));
    CHECK(l.load_map().size() == 1);
}

TEST_CASE("a library cycle is named", "[loader][os]") {
    const fs::path dir = test::so_dir("cycle");
    test::put(dir / "a.so", elf::write_shared_object(test::library("a", 1, {"b"})));
    test::put(dir / "b.so", elf::write_shared_object(test::library("b", 1, {"a"})));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    const LoadError e = error_of(l, test::program(1, {"a"}));
    CHECK(e.kind == LoadErrorKind::library);
    CHECK(has(e, "library cycle: a -> b -> a"));
}

TEST_CASE("a library needed by a library is found", "[loader][os]") {
    const fs::path d1 = test::so_dir("deep1");
    const fs::path d2 = test::so_dir("deep2");
    test::put(d1 / "a.so", elf::write_shared_object(test::library("a", 1, {"b"})));
    test::put(d2 / "b.so", elf::write_shared_object(test::library("b", 1)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {d1, d2}}};
    REQUIRE(l.load_program(elf::write_shared_object(test::program(1, {"a"})), "p"));
    const auto& map = l.load_map();
    REQUIRE(map.size() == 3);
    CHECK(map[0].name == "b");
    CHECK(map[1].name == "a");
    CHECK(map[1].needed == std::vector<std::string>{"b"});
}

TEST_CASE("a program needed as a library is refused", "[loader][os]") {
    const fs::path dir = test::so_dir("progaslib");
    test::put(dir / "q.so", elf::write_shared_object(test::program(1)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    CHECK(has(error_of(l, test::program(1, {"q"})), "q is a program, not a library"));
}
