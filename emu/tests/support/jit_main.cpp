// furca-emu for the end-to-end tests of the JIT compiler: it is on unless
// the arguments say otherwise, and compiles at the first execution.
#include <iostream>
#include <string_view>
#include <vector>

#include "ufork/cli/cli.hpp"
#include "ufork/core/config.hpp"

int main(int argc, char** argv) {
    ufork::jit_default = ufork::Jit::automatic;
    ufork::jit_threshold_default = 1;
    ufork::jit_checked_default = true;
    const std::vector<std::string_view> args(argv + 1, argv + argc);
    return ufork::cli::run_cli(args, std::cout, std::cerr);
}
