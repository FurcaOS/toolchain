// The notes of a Furca image or shared object (base §7.3).
#pragma once

#include <cstdint>
#include <expected>
#include <optional>
#include <vector>

#include "ufork/elf/elf.hpp"

namespace ufork::elf {

// The descriptor of NT_FURCA_TARGET.
struct TargetNote {
    std::uint8_t machine;  // 0 Js, 1 Rust, 2 Fpga, 3 Os
    std::uint8_t profile;  // 0 debug, 1 release
    std::uint32_t rom_capacity;
};

inline constexpr std::uint8_t MACHINE_OS = 3;

struct Notes {
    std::optional<std::vector<std::byte>> build_id;    // NT_GNU_BUILD_ID of "GNU"
    std::optional<TargetNote> target;                  // NT_FURCA_TARGET of "Furca"
    std::optional<std::vector<std::int32_t>> devices;  // NT_FURCA_DEVICES of "Furca"
};

// Reads the notes of a PT_NOTE segment. Notes of other owners and types are
// skipped; a Furca note whose descriptor has the wrong size is an error.
[[nodiscard]] std::expected<Notes, LoadError> read_notes(const ByteReader& file,
                                                         const ProgramHeader& segment);

}  // namespace ufork::elf
