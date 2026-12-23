// libFuzzer target: runs a generated program with and without the JIT
// compiler; both must give the same results, quotas and RAM.
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <span>

#include "support/differential.hpp"

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    const test::Pair p = test::run_generated(std::span{data, size});
    if (p.difference) {
        std::fprintf(stderr, "difference: %s\n", p.difference->c_str());
        std::abort();
    }
    return 0;
}
