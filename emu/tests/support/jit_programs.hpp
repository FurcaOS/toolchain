// Programs and configurations for the tests of native code.
#pragma once

#include <catch2/catch_test_macros.hpp>

#include "support/jit_machines.hpp"

namespace test {

inline void same(const Config& c, const QuadBuilder& b, std::int64_t limit, std::int64_t slice = 0,
                 int actors = 1) {
    const Pair p = run_both(c, [&](Machine& m) { start(m, b, actors); }, limit, slice);
    INFO("limit " << limit << ", slice " << slice);
    if (p.difference) FAIL(*p.difference);
}

}  // namespace test
