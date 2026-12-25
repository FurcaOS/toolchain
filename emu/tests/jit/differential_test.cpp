// Generated programs with and without the JIT compiler; jit_fuzz does the
// same without end.
#include <catch2/catch_test_macros.hpp>

#include <cstdlib>
#include <random>

#include "support/differential.hpp"

namespace {

// Every fourth seed from `first`: the parts are separate test cases, so that
// ctest can run them at the same time.
void run_seeds(unsigned first) {
    std::int64_t native = 0;
    std::int64_t loaded = 0;
    std::int64_t all = 0;
    const char* v = std::getenv("FURCA_JIT_SEEDS");
    const unsigned seeds = v != nullptr ? static_cast<unsigned>(std::atoi(v)) : 2000U;
    for (unsigned seed = first; seed < seeds; seed += 4) {
        std::mt19937 rng{seed};
        std::vector<std::uint8_t> data(1200);
        for (std::uint8_t& b : data)
            b = static_cast<std::uint8_t>(rng());
        const test::Pair p = test::run_generated(data, true);
        INFO("seed " << seed);
        if (p.difference) FAIL(*p.difference);
        native += p.jit->m.native_instructions();
        all += p.jit->m.instructions();
        loaded += p.jit->m.native_cache()->report().units_loaded;
    }
    INFO(native << " of " << all << " instructions were native");
    CHECK(native > all / 4);  // otherwise this compares little
    CHECK(loaded > seeds / 4);
}

}  // namespace

TEST_CASE("generated programs run the same, part 1", "[jit][differential]") {
    run_seeds(0);
}
TEST_CASE("generated programs run the same, part 2", "[jit][differential]") {
    run_seeds(1);
}
TEST_CASE("generated programs run the same, part 3", "[jit][differential]") {
    run_seeds(2);
}
TEST_CASE("generated programs run the same, part 4", "[jit][differential]") {
    run_seeds(3);
}
