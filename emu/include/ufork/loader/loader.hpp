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

struct LoadOptions {
    bool grant_all = false;  // the boot message holds every installed device
};

// An entry of the load map (design §5.4).
struct LoadedFile {
    std::string name;
    std::optional<std::vector<std::byte>> build_id;
    Raw base = 0;   // the first ROM quad of the file
    Raw quads = 0;  // its quads, from base
    elf::SymbolMap symbols;
    bool is_static = true;
};

// Loads files into one machine and keeps their load map.
class Loader {
public:
    explicit Loader(Machine& m, LoadOptions options = {}) : m_{m}, options_{options} {}

    // Loads a static image and boots it (design §5.1): checks, validates
    // every word, copies the segment into ROM, and puts the bootstrap event
    // on the event queue. On an error before the copy the machine is
    // unchanged.
    [[nodiscard]] std::expected<void, LoadError> load_image(std::span<const std::byte> file,
                                                            std::string name = "image");

    [[nodiscard]] const std::vector<LoadedFile>& load_map() const noexcept { return map_; }
    // The file whose ROM range holds the ROM pointer `w`.
    [[nodiscard]] const LoadedFile* file_at(Word w) const noexcept;

private:
    [[nodiscard]] std::expected<void, LoadError> boot();

    Machine& m_;
    LoadOptions options_;
    std::vector<LoadedFile> map_;
    std::vector<std::int64_t> grants_;  // the device keys of the boot message
};

// Reads the quads of a segment, and checks that quads 0 to 15 equal the
// reserved ROM, that every word is a fixnum or a ROM pointer below `quads`,
// and that quad 16 is an instruction (design §5.1, step 4).
[[nodiscard]] std::expected<std::vector<Quad>, LoadError> read_image_quads(
    const Machine& m, std::span<const std::byte> file, const ImageLayout& layout);

}  // namespace ufork
