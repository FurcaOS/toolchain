// The abort report of a dynamic program, through the load map and .symtab.
#include <catch2/catch_test_macros.hpp>

#include "support/hello_so.hpp"
#include "ufork/cli/report.hpp"
#include "ufork/devices/debug.hpp"

using namespace ufork;

TEST_CASE("an abort in a dynamic program names the file and the symbol", "[cli][report]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    Loader l{m, LoadOptions{.base_from = 0x1000}};
    REQUIRE(l.load_program(elf::write_shared_object(test::hello_so(false)), "examples.hello"));
    std::vector<std::string> reports;
    m.set_audit_fn([&](const Audit& a) { reports.push_back(cli::abort_report(m, l, a)); });
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(reports == std::vector<std::string>{"abort: #pattern at ^1006 (examples.hello + 0x0c0, "
                                              "in examples.hello::boot + 0x0c0)"});
}

TEST_CASE("without .symtab the report uses .dynsym", "[cli][report]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    Loader l{m, LoadOptions{.base_from = 0x1000}};
    auto s = test::hello_so(false);
    s.symbols.clear();
    REQUIRE(l.load_program(elf::write_shared_object(s), "examples.hello"));
    std::vector<std::string> reports;
    m.set_audit_fn([&](const Audit& a) { reports.push_back(cli::abort_report(m, l, a)); });
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(reports == std::vector<std::string>{"abort: #pattern at ^1006 (examples.hello + 0x0c0)"});
}
