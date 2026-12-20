#include <catch2/catch_test_macros.hpp>

TEST_CASE("core tests run", "[smoke]") {
    REQUIRE(1 + 1 == 2);
}
