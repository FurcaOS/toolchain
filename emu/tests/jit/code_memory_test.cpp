#include <catch2/catch_test_macros.hpp>

#include <array>
#include <bit>
#include <cstdint>

#include "ufork/jit/a64.hpp"
#include "ufork/jit/code_memory.hpp"
#include "ufork/jit/jit.hpp"

using namespace ufork;
using namespace ufork::jit;
using namespace ufork::jit::a64;

namespace {

UFORK_CALLS_GENERATED_CODE std::uint64_t call(const CodeMemory& m, std::size_t at) {
    return std::bit_cast<std::uint64_t (*)()>(m.base() + at)();
}

}  // namespace

TEST_CASE("code that is overwritten executes anew", "[jit][memory]") {
    auto m = CodeMemory::create(1);
    REQUIRE(m);
    CHECK(m->size() >= 4096);
    // With a stale instruction cache an old constant would come back.
    for (std::uint32_t i = 0; i < 20000; ++i) {
        const std::array<Code, 2> code{movz(Reg{0}, i), ret()};
        REQUIRE(m->write(64, code));
        REQUIRE(call(*m, 64) == i);
    }
}

TEST_CASE("code may cross pages but not the end", "[jit][memory]") {
    auto m = CodeMemory::create(100000);
    REQUIRE(m);
    const std::array<Code, 3> code{NOP, movz(Reg{0}, 5), ret()};
    REQUIRE(m->write(16384 - 4, code));
    REQUIRE(m->write(4096 - 8, code));
    CHECK(call(*m, 16384 - 4) == 5);
    CHECK(call(*m, 4096 - 8) == 5);
    CHECK_FALSE(m->write(m->size() - 8, code));
    CHECK_FALSE(m->write(m->size() + 4, code));
}

TEST_CASE("a refused mapping is reported", "[jit][memory]") {
    // More than any address space has.
    const auto m = CodeMemory::create(std::size_t{1} << 62);
    REQUIRE_FALSE(m);
    CHECK_FALSE(m.error().empty());
    Config c;
    c.jit_code_limit = std::size_t{1} << 62;
    const auto compiler = make_compiler(c);
    REQUIRE_FALSE(compiler);
    CHECK(compiler.error().starts_with("no executable memory: "));
}
