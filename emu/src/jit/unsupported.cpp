// The JIT compiler on hosts for which it cannot generate code.
#include "ufork/jit/jit.hpp"

namespace ufork::jit {

std::expected<std::unique_ptr<NativeCompiler>, std::string> make_compiler(const Config&) {
    return std::unexpected(std::string{"this host has no JIT compiler"});
}

}  // namespace ufork::jit
