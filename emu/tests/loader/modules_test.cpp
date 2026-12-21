// Operating-system mode: modules and interface hashes (design §6.3 step 4).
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

elf::Hash hash_of(std::uint8_t b) {
    elf::Hash h{};
    h.fill(std::byte{b});
    return h;
}

elf::DynamicSpec cell_library(std::uint8_t interface) {
    auto s = test::library("examples.cell", 2);
    s.modules.push_back(elf::ModuleSpec{
        .name = "examples.cell", .interface = hash_of(interface), .exported = true});
    s.modules.push_back(
        elf::ModuleSpec{.name = "examples.cell.impl", .interface = {}, .exported = false});
    return s;
}

elf::DynamicSpec cell_user(std::uint8_t interface, const std::string& module = "examples.cell") {
    auto s = test::program(1, {"examples.cell"});
    s.needed_modules.push_back(
        elf::NeededSpec{.name = module, .library = 0, .interface = hash_of(interface)});
    return s;
}

}  // namespace

TEST_CASE("an import with the library's interface loads", "[loader][os][modules]") {
    const fs::path dir = test::so_dir("modules-ok");
    test::put(dir / "examples.cell.so", elf::write_shared_object(cell_library(7)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    REQUIRE(l.load_program(elf::write_shared_object(cell_user(7)), "user"));
    REQUIRE(l.load_map().size() == 2);
    CHECK(l.load_map()[0].modules.size() == 2);
}

TEST_CASE("a module defined twice names both files", "[loader][os][modules]") {
    const fs::path dir = test::so_dir("modules-dup");
    test::put(dir / "examples.cell.so", elf::write_shared_object(cell_library(7)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    auto first = test::program(1);
    first.modules.push_back(elf::ModuleSpec{.name = "examples.cell", .exported = false});
    REQUIRE(l.load_program(elf::write_shared_object(first), "first"));
    const auto r = l.load_program(elf::write_shared_object(cell_user(7)), "user");
    REQUIRE_FALSE(r);
    CHECK(r.error().kind == LoadErrorKind::module);
    CHECK(has(r.error(), "module examples.cell is defined by first and by examples.cell"));
}

TEST_CASE("a stale interface is refused", "[loader][os][modules]") {
    const fs::path dir = test::so_dir("modules-stale");
    test::put(dir / "examples.cell.so", elf::write_shared_object(cell_library(7)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    const auto r = l.load_program(elf::write_shared_object(cell_user(8)), "user");
    REQUIRE_FALSE(r);
    CHECK(has(r.error(), "another interface of module examples.cell"));
}

TEST_CASE("a private module cannot be imported", "[loader][os][modules]") {
    const fs::path dir = test::so_dir("modules-private");
    test::put(dir / "examples.cell.so", elf::write_shared_object(cell_library(7)));
    Machine m;
    Loader l{m, LoadOptions{.lib_path = {dir}}};
    CHECK(has(
        l.load_program(elf::write_shared_object(cell_user(0, "examples.cell.impl")), "u").error(),
        "needs module examples.cell.impl, which examples.cell does not export"));
    CHECK(has(l.load_program(elf::write_shared_object(cell_user(0, "examples.none")), "u").error(),
              "needs module examples.none"));
}
