// Decoding DT_RELR, the compact relative relocations of the gABI, for
// 64-bit files (addendum A §7).
#pragma once

#include <cstdint>
#include <expected>
#include <span>
#include <vector>

#include "ufork/load_error.hpp"

namespace ufork::elf {

// The offsets of the relocated words: an even entry is the address of a word
// to relocate; an odd entry is a bitmap whose bits 1 to 63 relocate the 63
// words that follow the last address. A bitmap before any address is an
// error; `file_offset` locates the table in errors.
[[nodiscard]] std::expected<std::vector<std::uint64_t>, LoadError> decode_relr(
    std::span<const std::uint64_t> entries, std::uint64_t file_offset);

}  // namespace ufork::elf
