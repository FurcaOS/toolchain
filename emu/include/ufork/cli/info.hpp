// `furca-emu info`: the ELF header, the segments, the notes and the symbols
// of a file, without loading it into a machine.
#pragma once

#include <expected>
#include <iosfwd>
#include <span>

#include "ufork/load_error.hpp"

namespace ufork::cli {

[[nodiscard]] std::expected<void, LoadError> print_info(std::span<const std::byte> file,
                                                        std::ostream& out);

}  // namespace ufork::cli
