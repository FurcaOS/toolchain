#include "ufork/cli/cli.hpp"

#include <ostream>

#include "ufork/cli/options.hpp"

namespace ufork::cli {

int run_cli(std::span<const std::string_view> args, std::ostream& out, std::ostream& err) {
    const auto options = parse_options(args);
    if (!options) {
        err << "furca-emu: " << options.error().message << '\n' << usage();
        return EXIT_USAGE;
    }
    if (options->help) {
        out << usage();
        return EXIT_IDLE;
    }
    err << "furca-emu: this command is not implemented yet\n";
    return EXIT_USAGE;
}

}  // namespace ufork::cli
