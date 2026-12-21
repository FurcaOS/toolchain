// The directories open to the file-system device.
#include <catch2/catch_test_macros.hpp>

#include <unistd.h>

#include <filesystem>
#include <fstream>

#include "ufork/devices/sandbox.hpp"

using namespace ufork::devices;
namespace fs = std::filesystem;

namespace {

fs::path fresh(const std::string& name) {
    const auto d =
        fs::temp_directory_path() / ("furca-sandbox-" + std::to_string(::getpid())) / name;
    fs::remove_all(d);
    fs::create_directories(d);
    return fs::canonical(d);
}

void put(const fs::path& p, const std::string& text) {
    fs::create_directories(p.parent_path());
    std::ofstream{p} << text;
}

}  // namespace

TEST_CASE("relative paths start at the first directory", "[devices][fs]") {
    const auto root = fresh("relative");
    put(root / "in" / "a.o", "abc");
    const auto s = Sandbox::open({root}).value();
    CHECK(s.size("in/a.o").value() == 3u);
    CHECK(s.size("in/./a.o").value() == 3u);
    CHECK(s.size("in/../in/a.o").value() == 3u);
    CHECK_FALSE(s.size("in/b.o").value().has_value());  // missing
    CHECK(s.open_file("in/a.o", false));
    CHECK_FALSE(s.open_file("in/b.o", false));
    CHECK(s.open_file("in/b.o", true));
    CHECK(fs::exists(root / "in" / "b.o"));
}

TEST_CASE("paths cannot leave the directories", "[devices][fs]") {
    const auto root = fresh("escape");
    const auto outside = root.parent_path() / "escape-outside";
    put(outside / "secret", "x");
    put(root / "ok", "y");
    const auto s = Sandbox::open({root}).value();
    CHECK_FALSE(s.size("../escape-outside/secret"));
    CHECK_FALSE(s.open_file("../escape-outside/secret", false));
    CHECK_FALSE(s.open_file("a/../../escape-outside/secret", true));
    CHECK_FALSE(s.open_file("", false));
    CHECK_FALSE(s.open_file("a//b", true));
    CHECK_FALSE(s.open_file("dir/", true));
    CHECK_FALSE(s.open_file(std::string_view{"o\0k", 3}, false));
    CHECK_FALSE(fs::exists(root.parent_path() / "escape-outside" / "b"));
}

TEST_CASE("absolute paths must lie inside a directory", "[devices][fs]") {
    const auto a = fresh("abs-a");
    const auto b = fresh("abs-b");
    put(b / "x", "1234");
    const auto s = Sandbox::open({a, b}).value();
    CHECK(s.size((b / "x").string()).value() == 4u);
    CHECK_FALSE(s.size((a.parent_path() / "abs-c" / "x").string()));
    CHECK_FALSE(s.size(b.string() + "x/../x"));  // a sibling with a common prefix
    CHECK_FALSE(s.size("/etc/passwd"));
}

TEST_CASE("symbolic links are not followed", "[devices][fs]") {
    const auto root = fresh("links");
    const auto outside = root.parent_path() / "links-outside";
    put(outside / "secret", "x");
    fs::create_directory_symlink(outside, root / "dir");
    fs::create_symlink(outside / "secret", root / "file");
    const auto s = Sandbox::open({root}).value();
    CHECK_FALSE(s.open_file("dir/secret", false));
    CHECK_FALSE(s.open_file("file", false));
    CHECK_FALSE(s.size("file"));
}

TEST_CASE("a missing directory is refused", "[devices][fs]") {
    const auto r = Sandbox::open({"/nonexistent/furca"});
    REQUIRE_FALSE(r);
    CHECK(r.error() == "/nonexistent/furca is not a directory");
}
