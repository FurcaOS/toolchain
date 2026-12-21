// Loading Furca files into a machine (emulator design §5, §6): static images
// (base §7) now, shared objects and programs (addendum A) later.
#pragma once

#include <cstddef>
#include <cstdint>
#include <expected>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include "ufork/core/machine.hpp"
#include "ufork/elf/elf.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/elf/symbols.hpp"
#include "ufork/load_error.hpp"

namespace ufork {

inline constexpr std::uint64_t IMAGE_ENTRY = 0x200;  // quad 16 of 32 bytes
inline constexpr std::uint32_t ROM_CAPACITY_ANY = 0xFFFF'FFFF;

// What steps 1 to 3 of load_image found in a static image.
struct ImageLayout {
    elf::Header header;
    elf::ProgramHeader load;  // the one PT_LOAD segment
    elf::Notes notes;
    Raw quads = 0;  // the quads in the segment
};

// Steps 1 to 3 (design §5.1): the header with e_entry 0x200, one executable
// PT_LOAD segment at 0 of whole quads, one PT_NOTE segment, a target note for
// the machine Os whose ROM capacity the configured ROM meets, a segment that
// fits ROM, and every device of the devices note installed.
[[nodiscard]] std::expected<ImageLayout, LoadError> check_image(const Machine& m,
                                                                std::span<const std::byte> file);

}  // namespace ufork
