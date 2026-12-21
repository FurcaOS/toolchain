// Operating-system mode: ROM allocation and library search.
#include <catch2/catch_test_macros.hpp>

#include <unistd.h>

#include <fstream>

#include "ufork/loader/loader.hpp"

using namespace ufork;
namespace fs = std::filesystem;

namespace {

bool has(const LoadError& e, const std::string& s) {
    INFO(e.message);
    return e.message.find(s) != std::string::npos;
}

fs::path temp_dir(const std::string& name) {
    const fs::path d =
        fs::temp_directory_path() / ("furca-os-" + std::to_string(::getpid())) / name;
    fs::create_directories(d);
    return d;
}

}  // namespace

TEST_CASE("ROM is allocated first fit from quad 16", "[loader][os]") {
    RomAllocator a{16, 1000};
    CHECK(a.allocate(4).value() == 16);
    CHECK(a.allocate(8).value() == 20);
    a.release(16, 4);
    CHECK(a.allocate(2).value() == 16);
    CHECK(a.allocate(3).value() == 28);  // [18, 20) is too small
    CHECK(a.allocate(2).value() == 18);
    CHECK_FALSE(a.is_free(17));
    CHECK(a.is_free(31));
    CHECK(a.allocate(13, 0x100).value() == 0x100);
    CHECK(a.allocate(1, 0x100).value() == 0x10D);
}

TEST_CASE("released ROM merges with its neighbours", "[loader][os]") {
    RomAllocator a{16, 100};
    const Raw x = a.allocate(10).value();
    const Raw y = a.allocate(10).value();
    const Raw z = a.allocate(10).value();
    a.release(x, 10);
    a.release(z, 10);
    CHECK(a.extents().size() == 2);
    a.release(y, 10);
    CHECK(a.extents().size() == 1);
    CHECK(a.largest_free() == 84);
    CHECK(a.take(50, 5));
    CHECK_FALSE(a.take(52, 1));
    CHECK_FALSE(a.take(10, 1));  // below the allocator
}

TEST_CASE("exhausted ROM names the needed and the largest free size", "[loader][os]") {
    RomAllocator a{16, 100};
    REQUIRE(a.allocate(40));
    const auto r = a.allocate(50);
    REQUIRE_FALSE(r);
    CHECK(r.error().kind == LoadErrorKind::rom);
    CHECK(has(r.error(), "50 quads needed"));
    CHECK(has(r.error(), "largest free range has 44"));
}

TEST_CASE("the loader's ROM ends at the configured maximum", "[loader][os]") {
    Machine m{Config{.rom_max = 1000}};
    Loader loader{m};
    CHECK(loader.rom_allocator().largest_free() == 984);
    CHECK_FALSE(loader.rom_allocator().is_free(15));
}

TEST_CASE("libraries are found in the library directories in order", "[loader][os]") {
    const fs::path d1 = temp_dir("lib1");
    const fs::path d2 = temp_dir("lib2");
    std::ofstream(d2 / "examples.cell.so") << "x";
    Machine m;
    Loader loader{m, LoadOptions{.lib_path = {d1, d2}}};
    CHECK(loader.find_library("examples.cell").value() == d2 / "examples.cell.so");
    std::ofstream(d1 / "examples.cell.so") << "x";
    CHECK(loader.find_library("examples.cell").value() == d1 / "examples.cell.so");
}

TEST_CASE("a missing library names the library and the directories", "[loader][os]") {
    const fs::path d1 = temp_dir("empty1");
    const fs::path d2 = temp_dir("empty2");
    Machine m;
    Loader loader{m, LoadOptions{.lib_path = {d1, d2}}};
    const auto r = loader.find_library("examples.none");
    REQUIRE_FALSE(r);
    CHECK(r.error().kind == LoadErrorKind::library);
    CHECK(has(r.error(), "examples.none"));
    CHECK(has(r.error(), d1.string()));
    CHECK(has(r.error(), d2.string()));
    Loader bare{m};
    CHECK(has(bare.find_library("x").error(), "no library directory"));
}
