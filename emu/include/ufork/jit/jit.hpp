// The JIT compiler for AArch64 (emulator design §7.6).
#pragma once

#include <expected>
#include <memory>
#include <string>

#include "ufork/core/config.hpp"
#include "ufork/core/native.hpp"

namespace ufork::jit {

// A compiler for this host, or why there is none: another processor, or no
// executable memory.
[[nodiscard]] std::expected<std::unique_ptr<NativeCompiler>, std::string> make_compiler(
    const Config& config);

}  // namespace ufork::jit
