// furca-emu: runs uFork ELF files with 64-bit words.
#include <iostream>
#include <string_view>
#include <vector>

#include "ufork/cli/cli.hpp"

int main(int argc, char** argv) {
    const std::vector<std::string_view> args(argv + 1, argv + argc);
    return ufork::cli::run_cli(args, std::cout, std::cerr);
}
