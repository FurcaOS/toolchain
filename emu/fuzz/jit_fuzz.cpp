// libFuzzer target: runs a generated program with and without the JIT
// compiler; both must give the same results, quotas and RAM. A quarter of the
// inputs runs once more with the native code of the first run.
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <span>

#include "support/differential.hpp"

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    const test::Pair p = test::run_generated(std::span{data, size}, size % 4 == 0);
    if (p.difference) {
        std::fprintf(stderr, "difference: %s\n", p.difference->c_str());
        std::abort();
    }
    return 0;
}
