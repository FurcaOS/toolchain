// The command line of furca-emu (emulator design §10.2).
#pragma once

#include <cstdint>
#include <expected>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "ufork/core/config.hpp"

namespace ufork::cli {

enum class Command { run, os, info };

struct Options {
    Command command = Command::run;
    std::vector<std::string> files;
    std::vector<std::string> lib_path;
    std::vector<std::string> fs;  // the directories of the file-system device
    std::string jit_cache;        // the directory for native code, or empty
    Config config;
    std::int64_t max_steps = 0;  // 0: unlimited
    bool grant_all = false;
    bool trace = false;
    bool stats = false;  // print the steps and collections of the run
    bool fail_on_abort = false;
    bool help = false;
};

// A usage error: the tool prints the message and the usage, and exits 64.
struct UsageError {
    std::string message;
};

inline constexpr int EXIT_IDLE = 0;
inline constexpr int EXIT_LOAD = 1;
inline constexpr int EXIT_SIGNAL = 2;
inline constexpr int EXIT_STEPS = 3;
inline constexpr int EXIT_ABORT = 4;
inline constexpr int EXIT_USAGE = 64;  // EX_USAGE of sysexits.h

// Parses the arguments after the program name.
[[nodiscard]] std::expected<Options, UsageError> parse_options(
    std::span<const std::string_view> args);

[[nodiscard]] std::string usage();

}  // namespace ufork::cli
