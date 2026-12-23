// Makes the JIT compiler the default of every machine, at threshold 1.
#pragma once

#include <memory>
#include <stdexcept>
#include <utility>

#include "ufork/core/config.hpp"
#include "ufork/core/native.hpp"
#include "ufork/jit/jit.hpp"

namespace test {

inline std::unique_ptr<ufork::NativeCompiler> demand_compiler(const ufork::Config& c) {
    auto compiler = ufork::jit::make_compiler(c);
    if (!compiler) throw std::runtime_error(compiler.error());
    return std::move(*compiler);
}

inline void use_jit_everywhere() {
    ufork::jit_default = ufork::Jit::on;
    ufork::jit_threshold_default = 1;
    ufork::jit_checked_default = true;
    ufork::native_compiler_default = demand_compiler;
}

}  // namespace test
