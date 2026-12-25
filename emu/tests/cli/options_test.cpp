#include <catch2/catch_test_macros.hpp>

#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <sstream>

#include "support/hello_image.hpp"
#include "ufork/cli/cli.hpp"
#include "ufork/cli/options.hpp"
#include "ufork/core/config.hpp"

using namespace ufork;
using namespace ufork::cli;

namespace {

std::expected<Options, UsageError> parse(std::initializer_list<std::string_view> args) {
    const std::vector<std::string_view> v(args);
    return parse_options(v);
}

std::string error(std::initializer_list<std::string_view> args) {
    const auto r = parse(args);
    REQUIRE_FALSE(r);
    return r.error().message;
}

}  // namespace

TEST_CASE("defaults", "[cli][options]") {
    const auto o = parse({"run", "hello.elf"});
    REQUIRE(o);
    CHECK(o->command == Command::run);
    CHECK(o->files == std::vector<std::string>{"hello.elf"});
    CHECK(o->config.rom_max == 1u << 20);
    CHECK(o->config.ram_max == 1u << 22);
    CHECK(o->config.ram_init == 1u << 16);
    CHECK(o->config.quota_memory == 1 << 20);
    CHECK(o->config.quota_events == 1 << 16);
    CHECK(o->config.quota_cycles == 1 << 24);
    CHECK(o->config.refill == Refill::always);
    CHECK(o->max_steps == 0);
    CHECK(o->config.seed == 0);
    CHECK_FALSE(o->config.deterministic);
    CHECK_FALSE(o->grant_all);
    CHECK_FALSE(o->trace);
    CHECK_FALSE(o->stats);
    CHECK_FALSE(o->fail_on_abort);
    CHECK(o->fs.empty());
}

TEST_CASE("every option", "[cli][options]") {
    const auto o = parse({"os",
                          "a.so",
                          "b.so",
                          "--lib-path",
                          "lib",
                          "--lib-path=more",
                          "--rom-max",
                          "4096",
                          "--ram-max=0x10000",
                          "--ram-init",
                          "1024",
                          "--quota",
                          "1000,100,1000",
                          "--refill",
                          "never",
                          "--max-steps",
                          "100",
                          "--deterministic",
                          "--seed",
                          "42",
                          "--grant-all",
                          "--trace",
                          "--stats",
                          "--fail-on-abort"});
    REQUIRE(o);
    CHECK(o->command == Command::os);
    CHECK(o->files == std::vector<std::string>{"a.so", "b.so"});
    CHECK(o->lib_path == std::vector<std::string>{"lib", "more"});
    CHECK(o->config.rom_max == 4096);
    CHECK(o->config.ram_max == 0x10000);
    CHECK(o->config.ram_init == 1024);
    CHECK(o->config.quota_memory == 1000);
    CHECK(o->config.quota_events == 100);
    CHECK(o->config.quota_cycles == 1000);
    CHECK(o->config.refill == Refill::never);
    CHECK(o->max_steps == 100);
    CHECK(o->config.deterministic);
    CHECK(o->config.seed == 42);
    CHECK(o->grant_all);
    CHECK(o->trace);
    CHECK(o->stats);
    CHECK(o->fail_on_abort);
}

TEST_CASE("bad command lines", "[cli][options]") {
    CHECK(error({"run", "x", "--ram-max", "lots"}) ==
          "--ram-max: 'lots' is not a number from 32 to 1152921504606846976");
    CHECK(error({"run", "x", "--ram-init", "100000", "--ram-max", "65536"}) ==
          "--ram-init 100000 is larger than --ram-max 65536");
    CHECK(error({"run", "x", "--frobnicate"}) == "unknown option '--frobnicate'");
    CHECK(error({"jump", "x"}) == "unknown command 'jump'");
    CHECK(error({"run"}) == "the command needs exactly one file");
    CHECK(error({"run", "a", "b"}) == "the command needs exactly one file");
    CHECK(error({"os"}) == "os needs at least one file");
    CHECK(error({}) == "no command");
    CHECK(error({"run", "x", "--quota", "1,2"}) == "--quota: '1,2' is not MEMORY,EVENTS,CYCLES");
    CHECK(error({"run", "x", "--refill", "sometimes"}) ==
          "--refill: 'sometimes' is not always or never");
    CHECK(error({"run", "x", "--max-steps"}) == "--max-steps needs a value");
    CHECK(error({"run", "x", "--max-steps", "0"}).starts_with("--max-steps: '0'"));
    CHECK(error({"run", "x", "--trace=yes"}) == "--trace takes no value");
}

TEST_CASE("help needs no command", "[cli][options]") {
    const auto o = parse({"--help"});
    REQUIRE(o);
    CHECK(o->help);
    CHECK(usage().starts_with("usage: furca-emu run FILE"));
}

#include <sstream>

#include "ufork/cli/cli.hpp"

TEST_CASE("usage errors exit with 64 and print the usage", "[cli][options]") {
    std::ostringstream out;
    std::ostringstream err;
    const std::vector<std::string_view> args{"run", "x", "--ram-max", "lots"};
    CHECK(run_cli(args, out, err) == EXIT_USAGE);
    CHECK(err.str().starts_with("furca-emu: --ram-max: 'lots'"));
    CHECK(err.str().find("usage: furca-emu") != std::string::npos);
    CHECK(out.str().empty());
}

TEST_CASE("--help prints the usage and exits with 0", "[cli][options]") {
    std::ostringstream out;
    std::ostringstream err;
    const std::vector<std::string_view> args{"--help"};
    CHECK(run_cli(args, out, err) == EXIT_IDLE);
    CHECK(out.str() == usage());
}

TEST_CASE("the fs option is repeatable and names existing directories", "[cli][options]") {
    namespace fs = std::filesystem;
    const fs::path a = fs::temp_directory_path() / ("furca-opt-fs-" + std::to_string(::getpid()));
    const fs::path b = a / "b";
    fs::create_directories(b);
    const std::string as = a.string();
    const std::string bs = b.string();
    const auto o = parse({"run", "x.elf", "--fs", as, "--fs=" + bs});
    REQUIRE(o);
    CHECK(o->fs == std::vector<std::string>{as, bs});
    const std::string missing = (a / "missing").string();
    const auto e = error({"run", "x.elf", "--fs", missing});
    CHECK(e == "--fs: '" + missing + "' is not a directory");
    CHECK(error({"run", "x.elf", "--fs"}) == "--fs needs a value");
    fs::remove_all(a);
}

TEST_CASE("the option --jit", "[cli][options][jit]") {
    CHECK(parse({"run", "a.elf"})->config.jit == Jit::off);
    CHECK(parse({"run", "a.elf", "--jit", "auto"})->config.jit == Jit::automatic);
    CHECK(parse({"run", "a.elf", "--jit", "on"})->config.jit == Jit::on);
    CHECK(parse({"run", "a.elf", "--jit", "off"})->config.jit == Jit::off);
    CHECK(error({"run", "a.elf", "--jit", "maybe"}).find("--jit: 'maybe'") != std::string::npos);
    CHECK(error({"run", "a.elf", "--jit"}).find("--jit") != std::string::npos);
    CHECK(error({"run", "a.elf", "--jit", "on", "--trace"}).find("--trace") != std::string::npos);
    CHECK(parse({"run", "a.elf", "--jit", "auto", "--trace"}));
}

TEST_CASE("the option --jit-cache names an existing directory and needs --jit",
          "[cli][options][jit]") {
    namespace fs = std::filesystem;
    const fs::path a =
        fs::temp_directory_path() / ("furca-opt-cache-" + std::to_string(::getpid()));
    fs::create_directories(a);
    const std::string as = a.string();
    CHECK(parse({"run", "a.elf"})->jit_cache.empty());
    CHECK(parse({"run", "a.elf", "--jit", "on", "--jit-cache", as})->jit_cache == as);
    CHECK(parse({"run", "a.elf", "--jit-cache=" + as, "--jit", "auto"})->jit_cache == as);
    const std::string needs = "--jit-cache needs --jit on or --jit auto";
    CHECK(error({"run", "a.elf", "--jit-cache", as}) == needs);
    CHECK(error({"run", "a.elf", "--jit", "off", "--jit-cache", as}) == needs);
    CHECK(error({"run", "a.elf", "--jit", "on", "--jit-cache"}) == "--jit-cache needs a value");
    const std::string missing = (a / "missing").string();
    CHECK(error({"run", "a.elf", "--jit", "on", "--jit-cache", missing}) ==
          "--jit-cache: '" + missing + "' is not a directory");
    CHECK_FALSE(fs::exists(missing));
    fs::remove_all(a);
}

TEST_CASE("the host refuses executable memory", "[cli][jit]") {
    const auto bytes = elf::write_image(test::hello_image());
    const auto path = std::filesystem::temp_directory_path() /
                      ("furca-jit-refused-" + std::to_string(::getpid()) + ".elf");
    std::ofstream{path, std::ios::binary}.write(reinterpret_cast<const char*>(bytes.data()),
                                                static_cast<std::streamsize>(bytes.size()));
    const std::string file = path.string();
    const auto run = [&](std::string_view jit) {
        const std::size_t limit = std::exchange(jit_code_limit_default, std::size_t{1} << 62);
        std::ostringstream out;
        std::ostringstream err;
        const std::vector<std::string_view> args{"run", file, "--stats", "--jit", jit};
        const int status = run_cli(args, out, err);
        jit_code_limit_default = limit;
        return std::pair{status, err.str()};
    };
    const auto [automatic, quiet] = run("auto");
    CHECK(automatic == 0);
    CHECK(quiet.starts_with("#hello\n"));
    CHECK(quiet.find(" native ") == std::string::npos);
    const auto [demanded, message] = run("on");
    CHECK(demanded == 64);
    CHECK(message.starts_with("furca-emu: --jit on: "));
    CHECK(message.find("usage: ") != std::string::npos);
    std::filesystem::remove(path);
}
