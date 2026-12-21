// The furca-emu tool as a function, so that tests can run it in-process.
#pragma once

#include <iosfwd>
#include <span>
#include <string_view>

namespace ufork::cli {

// Runs the tool on the arguments after the program name; returns the exit
// status.
int run_cli(std::span<const std::string_view> args, std::ostream& out, std::ostream& err);

}  // namespace ufork::cli
