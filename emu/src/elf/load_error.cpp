#include "ufork/load_error.hpp"

#include <array>
#include <cstdio>

namespace ufork {

std::string LoadError::to_string() const {
    if (!offset) return message;
    std::array<char, 32> buf{};
    std::snprintf(buf.data(), buf.size(),
                  "offset 0x%llx: ", static_cast<unsigned long long>(*offset));
    return std::string{buf.data()} + message;
}

}  // namespace ufork
