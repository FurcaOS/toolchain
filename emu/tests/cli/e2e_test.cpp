// Runs the built furca-emu on images written by the test writer.
#include <catch2/catch_test_macros.hpp>

#include <sys/wait.h>
#include <unistd.h>

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <sstream>

#include "support/hello_image.hpp"

using namespace ufork;
namespace fs = std::filesystem;

namespace {

struct Result {
    int status;
    std::string out;
    std::string err;
};

fs::path work_dir() {
    static const fs::path dir = [] {
        const fs::path d =
            fs::temp_directory_path() / ("furca-emu-e2e-" + std::to_string(::getpid()));
        fs::create_directories(d);
        return d;
    }();
    return dir;
}

fs::path write(const std::string& name, const std::vector<std::byte>& bytes) {
    const fs::path p = work_dir() / name;
    std::ofstream f(p, std::ios::binary);
    f.write(reinterpret_cast<const char*>(bytes.data()),
            static_cast<std::streamsize>(bytes.size()));
    return p;
}

std::string slurp(const fs::path& p) {
    std::ifstream f(p);
    std::stringstream s;
    s << f.rdbuf();
    return s.str();
}

Result run(const std::string& args) {
    const fs::path out = work_dir() / "stdout.txt";
    const fs::path err = work_dir() / "stderr.txt";
    const std::string cmd = std::string("'") + FURCA_EMU_PATH + "' " + args + " >'" + out.string() +
                            "' 2>'" + err.string() + "'";
    const int raw = std::system(cmd.c_str());
    REQUIRE(WIFEXITED(raw));
    return Result{WEXITSTATUS(raw), slurp(out), slurp(err)};
}

// An image whose entry loops forever.
std::vector<std::byte> loop_image() {
    elf::ImageSpec spec;
    const auto r = reserved_rom();
    spec.rom.assign(r.begin(), r.end());
    spec.rom.push_back(Quad{INSTR_T, fix(0), UNDEF, Word::rom(16)});  // debug, then itself
    return elf::write_image(spec);
}

}  // namespace

TEST_CASE("run the hello image", "[cli][e2e]") {
    const auto f = write("hello.elf", elf::write_image(test::hello_image()));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err == "#hello\n");
    CHECK(r.out.empty());
}

TEST_CASE("an abort is reported with its site and symbol", "[cli][e2e]") {
    const auto f = write("hello-nodebug.elf", elf::write_image(test::hello_image(false)));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err ==
          "abort: #pattern at ^0017 (hello-nodebug + 0x2e0, in examples.hello::boot + 0x0c0)\n");
    CHECK(run("run '" + f.string() + "' --fail-on-abort").status == 4);
}

TEST_CASE("a stripped image reports the site without a symbol", "[cli][e2e]") {
    const auto f = write("stripped.elf", elf::write_image(test::hello_image(false, false)));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.err == "abort: #pattern at ^0017 (stripped + 0x2e0)\n");
}

TEST_CASE("an exhausted quota exits with 2", "[cli][e2e]") {
    const auto f = write("loop.elf", loop_image());
    const auto r = run("run '" + f.string() + "' --refill never --quota 1000,100,1000");
    CHECK(r.status == 2);
    CHECK(r.err.find("E_CPU_LIM") != std::string::npos);
}

TEST_CASE("the step limit exits with 3", "[cli][e2e]") {
    const auto f = write("loop.elf", loop_image());
    CHECK(run("run '" + f.string() + "' --max-steps 100").status == 3);
}

TEST_CASE("a load error exits with 1", "[cli][e2e]") {
    auto bytes = elf::write_image(test::hello_image());
    bytes[25] = std::byte{1};  // e_entry, little-endian: 0x200 becomes 0x100
    const auto f = write("broken.elf", bytes);
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 1);
    CHECK(r.err.find("e_entry is 0x100") != std::string::npos);
    CHECK(run("run '" + (work_dir() / "missing.elf").string() + "'").status == 1);
}

TEST_CASE("a usage error exits with 64", "[cli][e2e]") {
    CHECK(run("run x --ram-max lots").status == 64);
}
