// Runs the built furca-emu on images written by the test writer.
#include <algorithm>
#include <catch2/catch_test_macros.hpp>

#include <sys/wait.h>
#include <unistd.h>

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <sstream>

#include "support/device_images.hpp"
#include "support/hello_image.hpp"
#include "support/hello_so.hpp"
#include "support/protocol_lib.hpp"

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

// The tool under test: another build of it if the environment names one.
std::string tool() {
    const char* v = std::getenv("FURCA_EMU");
    return v != nullptr ? v : FURCA_EMU_PATH;
}

// Runs furca-emu with `input` on standard input, or with /dev/null.
Result run(const std::string& args, const std::string& input = "", bool dev_null = false) {
    fs::path in = "/dev/null";
    if (!dev_null) {
        in = work_dir() / "stdin.txt";
        std::ofstream f(in, std::ios::binary);
        f << input;
    }
    const fs::path out = work_dir() / "stdout.txt";
    const fs::path err = work_dir() / "stderr.txt";
    const std::string cmd = "'" + tool() + "' " + args + " <'" + in.string() + "' >'" +
                            out.string() + "' 2>'" + err.string() + "'";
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

TEST_CASE("the option --stats reports the steps, instructions and collections of the run",
          "[cli][e2e]") {
    const auto f = write("hello-stats.elf", elf::write_image(test::hello_image()));
    const auto r = run("run '" + f.string() + "' --stats");
    CHECK(r.status == 0);
    CHECK(r.err.starts_with("#hello\nfurca-emu: "));
    CHECK(r.err.find(" steps, ") != std::string::npos);
    CHECK(r.err.find(" instructions, ") != std::string::npos);
    if (tool() == FURCA_EMU_PATH) CHECK(r.err.ends_with(" garbage collections\n"));
}

TEST_CASE("the option --jit changes only the time and the statistics", "[cli][e2e][jit]") {
    const auto f = write("jit-loop.elf", loop_image());
    const auto run_loop = [&](const std::string& options) {
        return run("run '" + f.string() + "' --stats --max-steps 100001 " + options);
    };
    const auto off = run_loop("--jit off");
    CHECK(off.status == 3);
    CHECK(off.err.find(" garbage collections\n") != std::string::npos);
    CHECK(off.err.find(" native ") == std::string::npos);
    CHECK(run_loop("--jit off --trace").status == 3);
    const auto automatic = run_loop("--jit auto");
    CHECK(automatic.status == 3);
#if UFORK_JIT_AVAILABLE
    const auto on = run_loop("--jit on");
    CHECK(on.status == 3);
    const std::string counts = "100001 steps, 100000 instructions, ";
    CHECK(off.err.find(counts) != std::string::npos);
    CHECK(on.err.find(counts) != std::string::npos);
    CHECK(on.err.find(" native instructions, ") != std::string::npos);
    CHECK(on.err.find("furca-emu: 0 native") == std::string::npos);
    CHECK(on.err.find(" bytes of native code\n") != std::string::npos);
#else
    const auto on = run_loop("--jit on");
    CHECK(on.status == 64);
    CHECK(on.err.find("--jit on: ") != std::string::npos);
    CHECK(on.err.find("usage: ") != std::string::npos);
#endif
}

TEST_CASE("the option --jit-cache keeps native code between runs", "[cli][e2e][jit]") {
    if (UFORK_JIT_AVAILABLE == 0) SKIP("no JIT compiler");
    const auto f = write("cache-loop.elf", loop_image());
    const fs::path cache = work_dir() / "native";
    fs::remove_all(cache);
    fs::create_directory(cache);
    fs::permissions(cache, fs::perms::owner_all);
    const std::string command =
        "run '" + f.string() + "' --max-steps 100001 --jit on --jit-cache '" + cache.string() + "'";
    const auto files = [&] {
        return std::distance(fs::directory_iterator{cache}, fs::directory_iterator{});
    };
    const auto first = run(command + " --stats");
    CHECK(first.status == 3);
    CHECK(first.err.find("furca-emu: 0 units loaded from the cache, ") != std::string::npos);
    CHECK(files() == 1);
    const auto second = run(command + " --stats");
    CHECK(second.status == 3);
    CHECK(second.err.find(", 0 units compiled, ") != std::string::npos);
    CHECK(second.err.find(" units loaded from the cache, 0 bytes written to it\n") !=
          std::string::npos);
    CHECK(second.err.find("furca-emu: 0 units loaded") == std::string::npos);
    // The same steps and instructions.
    CHECK(second.err.substr(0, second.err.find('\n')) == first.err.substr(0, first.err.find('\n')));

    const auto reachable = run(command + " --stats --fs '" + work_dir().string() + "'");
    CHECK(reachable.status == 3);
    CHECK(reachable.err.find("furca-emu: cache not used: the program can use ") !=
          std::string::npos);
    fs::permissions(cache, fs::perms::all);
    const auto open = run(command + " --stats");
    CHECK(open.err.find("furca-emu: cache not used: others can write to the directory\n") !=
          std::string::npos);
    CHECK(run(command).err == "furca-emu: stopped after 100001 steps\n");
}

TEST_CASE("runs at the same time leave one complete cache file", "[cli][e2e][jit]") {
    if (UFORK_JIT_AVAILABLE == 0) SKIP("no JIT compiler");
    const auto f = write("cache-many.elf", loop_image());
    const fs::path cache = work_dir() / "native-many";
    fs::remove_all(cache);
    fs::create_directory(cache);
    fs::permissions(cache, fs::perms::owner_all);
    const std::string one = "'" + tool() + "' run '" + f.string() +
                            "' --max-steps 100001 --jit on --jit-cache '" + cache.string() + "'";
    std::string all;
    for (int i = 0; i < 8; ++i) {
        const std::string log = (cache.string() + "-" + std::to_string(i));
        all += "(" + one + " 2>'" + log + "'; echo $? >>'" + log + "') & ";
    }
    REQUIRE(std::system((all + "wait").c_str()) == 0);
    for (int i = 0; i < 8; ++i) {
        CHECK(slurp(cache.string() + "-" + std::to_string(i)) ==
              "furca-emu: stopped after 100001 steps\n3\n");
    }
    CHECK(std::distance(fs::directory_iterator{cache}, fs::directory_iterator{}) == 1);
    const auto after = run("run '" + f.string() + "' --max-steps 100001 --stats --jit on " +
                           "--jit-cache '" + cache.string() + "'");
    CHECK(after.err.find(", 0 units compiled, ") != std::string::npos);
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

TEST_CASE("the fs option serves the file-system device to a program that lists it", "[cli][e2e]") {
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 4, 103};
    const auto f = write("hello-fs.elf", elf::write_image(spec));
    const fs::path dir = work_dir() / "fs-root";
    fs::create_directories(dir);
    const auto with = run("run '" + f.string() + "' --fs '" + dir.string() + "'");
    CHECK(with.status == 0);
    CHECK(with.err == "#hello\n");
    const auto without = run("run '" + f.string() + "'");
    CHECK(without.status == 1);
    CHECK(without.err.find("needs device 103") != std::string::npos);
    const auto missing = run("run '" + f.string() + "' --fs '" + (dir / "nope").string() + "'");
    CHECK(missing.status == 64);
    CHECK(missing.err.find((dir / "nope").string()) != std::string::npos);
}

TEST_CASE("info prints the header, segments, notes and symbols", "[cli][e2e]") {
    const auto f = write("hello-info.elf", elf::write_image(test::hello_image()));
    const auto r = run("info '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err.empty());
    const auto has = [&](const std::string& s) {
        INFO(r.out);
        CHECK(r.out.find(s) != std::string::npos);
    };
    has("type      ET_EXEC (static image)\n");
    has("entry     0x200\n");
    has("PT_LOAD    offset 0x");
    has("R-X (45 quads)\n");
    has("PT_NOTE");
    has("target    machine Os, profile debug, ROM capacity any\n");
    has("devices   0\n");
    has("build id  ");
    has("^0011  0x000220 size 0x0180 FUNC    GLOBAL examples.hello::boot\n");
}

TEST_CASE("info of a stripped image says so", "[cli][e2e]") {
    const auto f = write("stripped-info.elf", elf::write_image(test::hello_image(true, false)));
    const auto r = run("info '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.out.find("Symbols\n  none (stripped)\n") != std::string::npos);
}

TEST_CASE("info of a broken file is a load error", "[cli][e2e]") {
    auto bytes = elf::write_image(test::hello_image());
    bytes[18] = std::byte{0};  // e_machine
    const auto f = write("broken-info.elf", bytes);
    CHECK(run("info '" + f.string() + "'").status == 1);
}

TEST_CASE("trace prints each instruction with the stack", "[cli][e2e]") {
    elf::ImageSpec spec;
    const auto rr = reserved_rom();
    spec.rom.assign(rr.begin(), rr.end());
    spec.rom.push_back(Quad{INSTR_T, fix(static_cast<Num>(Op::dup)), fix(0), Word::rom(0x11)});
    spec.rom.push_back(Quad{INSTR_T, fix(static_cast<Num>(Op::push)), fix(1), Word::rom(0x12)});
    spec.rom.push_back(Quad{INSTR_T, fix(static_cast<Num>(Op::end)), fix(1), UNDEF});
    const auto f = write("traced.elf", elf::write_image(spec));
    const auto r = run("run '" + f.string() + "' --trace");
    CHECK(r.status == 0);
    CHECK(r.err ==
          "^0010  dup 0                  stack: empty\n"
          "^0011  push +1                stack: empty\n"
          "^0012  end commit             stack: +1\n");
}

TEST_CASE("the echo program copies standard input", "[cli][e2e][devices]") {
    const auto f = write("echo.elf", test::echo_image());
    for (const char* mode : {"", " --deterministic"}) {
        const auto r = run("run '" + f.string() + "'" + mode, "abc\nd\xC3\xA9");
        CHECK(r.status == 0);
        CHECK(r.out == "abc\nd\xC3\xA9");
        CHECK(r.err.empty());
    }
}

TEST_CASE("deterministic runs repeat their output", "[cli][e2e][devices]") {
    const auto echo = write("echo-det.elf", test::echo_image());
    const auto e1 = run("run '" + echo.string() + "' --deterministic", "xyz");
    const auto e2 = run("run '" + echo.string() + "' --deterministic", "xyz");
    CHECK(e1.out == e2.out);
    CHECK(e1.status == e2.status);

    const auto timer = write("timer.elf", test::timer_image());
    const auto t1 = run("run '" + timer.string() + "' --deterministic --seed 7");
    const auto t2 = run("run '" + timer.string() + "' --deterministic --seed 7");
    CHECK(t1.status == 0);
    CHECK(t1.err == t2.err);
    REQUIRE(t1.err.starts_with("+"));
    CHECK(std::stoll(t1.err.substr(1)) >= 50'000);

    const auto random = write("random.elf", test::random_image());
    const auto r1 = run("run '" + random.string() + "' --deterministic --seed 7");
    const auto r2 = run("run '" + random.string() + "' --deterministic --seed 7");
    const auto r3 = run("run '" + random.string() + "' --deterministic --seed 8");
    CHECK(std::count(r1.err.begin(), r1.err.end(), '\n') == 10);
    CHECK(r1.err == r2.err);
    CHECK(r1.err != r3.err);
}

TEST_CASE("a real timer waits", "[cli][e2e][devices]") {
    const auto timer = write("timer-real.elf", test::timer_image());
    const auto t = run("run '" + timer.string() + "'");
    CHECK(t.status == 0);
    REQUIRE(t.err.starts_with("+"));
    CHECK(std::stoll(t.err.substr(1)) >= 50'000);
}

TEST_CASE("the echo program ends on a device at its end", "[cli][e2e][devices]") {
    // poll(2) does not work on devices on macOS; /dev/null must still end.
    const auto f = write("echo-null.elf", test::echo_image());
    const auto r = run("run '" + f.string() + "'", "", true);
    CHECK(r.status == 0);
    CHECK(r.out.empty());
}

TEST_CASE("grant-all gives an image the devices it does not list", "[cli][e2e]") {
    const auto f = write("hello-grant.elf", elf::write_image(test::hello_image(false)));
    const auto r = run("run '" + f.string() + "' --grant-all");
    CHECK(r.status == 0);
    CHECK(r.err == "#hello\n");
}

TEST_CASE("an image that needs a missing device does not load", "[cli][e2e]") {
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 11};
    const auto f = write("hello-host.elf", elf::write_image(spec));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 1);
    CHECK(r.err.find("needs device 11") != std::string::npos);
}

namespace {

// Writes `bytes` as `name` in a directory of its own, `sub`.
fs::path write_in(const std::string& sub, const std::string& name,
                  const std::vector<std::byte>& bytes) {
    const fs::path d = work_dir() / sub;
    fs::create_directories(d);
    const fs::path p = d / name;
    test::put(p, bytes);
    return p;
}

}  // namespace

TEST_CASE("run enters operating-system mode for a dynamic program", "[cli][e2e][os]") {
    const auto f =
        write_in("os-hello", "examples.hello.so", elf::write_shared_object(test::hello_so()));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err == "#hello\n");
}

TEST_CASE("an abort in a dynamic program is reported by file and symbol", "[cli][e2e][os]") {
    const auto f = write_in("os-nodebug", "examples.hello.so",
                            elf::write_shared_object(test::hello_so(false)));
    const auto r = run("run '" + f.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err ==
          "abort: #pattern at ^0016 (examples.hello + 0x0c0, in examples.hello::boot + 0x0c0)\n");
}

TEST_CASE("os starts several programs in order", "[cli][e2e][os]") {
    const auto hello =
        write_in("os-two", "examples.hello.so", elf::write_shared_object(test::hello_so()));
    const auto lib_dir = work_dir() / "os-two-lib";
    fs::create_directories(lib_dir);
    test::put(lib_dir / "examples.cell.so", elf::write_shared_object(test::protocol_library()));
    const auto user =
        write_in("os-two", "user.so", elf::write_shared_object(test::protocol_user()));
    const auto r = run("os '" + hello.string() + "' '" + user.string() + "' --lib-path '" +
                       lib_dir.string() + "'");
    CHECK(r.status == 0);
    CHECK(r.err == "#hello\n(+536870912 +536870913 +536870914)\n");
    CHECK(run("os '" + user.string() + "'").err.find("library examples.cell not found") !=
          std::string::npos);
}

TEST_CASE("a static image in os is a load error", "[cli][e2e][os]") {
    const auto f = write("static-in-os.elf", elf::write_image(test::hello_image()));
    const auto r = run("os '" + f.string() + "'");
    CHECK(r.status == 1);
    CHECK(r.err.find("must be ET_DYN") != std::string::npos);
}

TEST_CASE("info describes a dynamic program", "[cli][e2e][os]") {
    const auto f =
        write_in("os-info", "examples.hello.so", elf::write_shared_object(test::hello_so()));
    const auto r = run("info '" + f.string() + "'");
    CHECK(r.status == 0);
    const auto has = [&](const std::string& s) {
        INFO(r.out);
        CHECK(r.out.find(s) != std::string::npos);
    };
    has("type      ET_DYN (shared object)\n");
    has("PT_LOAD    offset");
    has("R-X (13 quads)\n");
    has("R-- (");
    has("PT_DYNAMIC");
    has("target    machine Os, profile debug, ROM capacity 0 quads\n");
    has("devices   0\n");
    has("DT_RELR");
    has("DT_RELRSZ            0x10\n");
    has("kind                 program (DF_1_PIE)\n");
    has("examples.hello  interface ");
    has("  private\n");
    has("#hello\n");
    has("#pattern\n");
    has("ATOM    GLOBAL #hello");
    has("examples.hello::boot\n");
}
