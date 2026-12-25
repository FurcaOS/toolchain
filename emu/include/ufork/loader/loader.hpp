// Loading Furca files into a machine (emulator design §5, §6): static images
// (base §7), and in operating-system mode dynamic programs with their
// shared libraries (addendum A).
#pragma once

#include <cstddef>
#include <cstdint>
#include <expected>
#include <filesystem>
#include <functional>
#include <map>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include "ufork/core/machine.hpp"
#include "ufork/elf/dynamic.hpp"
#include "ufork/elf/elf.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/elf/symbols.hpp"
#include "ufork/load_error.hpp"
#include "ufork/loader/rom_alloc.hpp"

namespace ufork {

inline constexpr std::uint64_t IMAGE_ENTRY = 0x200;  // quad 16 of 32 bytes
inline constexpr std::uint32_t ROM_CAPACITY_ANY = 0xFFFF'FFFF;

// What steps 1 to 3 of load_image found in a static image.
struct ImageLayout {
    elf::Header header{};
    elf::ProgramHeader load{};  // the one PT_LOAD segment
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
    // Where `DT_NEEDED` libraries are found, as <name>.so, in order.
    std::vector<std::filesystem::path> lib_path{};
    // Tests only: allocate ROM at or above this quad, to pin a base.
    std::optional<Raw> base_from{};
};

// The first quad of the placed tag blocks (addendum §6.2).
inline constexpr Num PLACED_TAGS_BASE = Num{1} << 29;

// A tag block in the machine.
struct TagBlock {
    Num size = 0;
    std::string name;  // its symbol
    std::string file;  // the file that owns it
    bool fixed = false;
};

// An entry of the load map (design §5.4).
struct LoadedFile {
    std::string name;
    std::optional<std::vector<std::byte>> build_id;
    Raw base = 0;   // the first ROM quad of the file
    Raw quads = 0;  // its quads, from base
    elf::SymbolMap symbols;
    bool is_static = true;
    // Shared objects only (addendum §11.2).
    bool is_program = false;
    std::vector<elf::Symbol> dynsyms{};
    std::map<std::string, Num> tags{};        // the bases of its tag blocks, by symbol
    std::vector<std::string> needed{};        // the names of its DT_NEEDED files
    std::vector<elf::ModuleEntry> modules{};  // .furca.modules
    // Programs only: the behavior of the bootstrap actor, B + e_entry / 32,
    // and the devices of NT_FURCA_DEVICES.
    Word entry = UNDEF;
    std::optional<std::vector<std::int32_t>> devices{};
};

struct SharedFile;  // a shared object after the checks (dynamic.cpp)

// Loads files into one machine and keeps their load map.
class Loader {
public:
    // Unloads, after each collection of `m`, the shared objects that
    // nothing reaches any more (addendum A §10.2).
    explicit Loader(Machine& m, LoadOptions options = {})
        : m_{m}, options_{std::move(options)}, rom_{ROM_BASE_OFS, m.config().rom_max} {
        m_.set_after_gc([this] { unload_unreached(); });
    }
    Loader(const Loader&) = delete;
    Loader& operator=(const Loader&) = delete;
    Loader(Loader&&) = delete;
    Loader& operator=(Loader&&) = delete;
    ~Loader() {
        m_.set_after_gc({});
        m_.set_rom_ranges({});
    }

    // Loads a static image and boots it (design §5.1): checks, validates
    // every word, copies the segment into ROM, and puts the bootstrap event
    // on the event queue. On an error before the copy the machine is
    // unchanged.
    [[nodiscard]] std::expected<void, LoadError> load_image(std::span<const std::byte> file,
                                                            std::string name = "image");

    // Operating-system mode (design §6.3): loads a dynamic program, `ET_DYN`
    // with DF_1_PIE, and the libraries it needs, and starts it.
    [[nodiscard]] std::expected<void, LoadError> load_program(std::span<const std::byte> file,
                                                              const std::string& name);

    // The path of library `name`: the first <name>.so in the library
    // directories; a LoadError naming the library and the directories.
    [[nodiscard]] std::expected<std::filesystem::path, LoadError> find_library(
        const std::string& name) const;

    [[nodiscard]] const std::vector<LoadedFile>& load_map() const noexcept { return map_; }
    [[nodiscard]] const RomAllocator& rom_allocator() const noexcept { return rom_; }
    [[nodiscard]] const std::map<Num, TagBlock>& tag_blocks() const noexcept { return tags_; }
    // The atom `#name`, if the machine has it.
    [[nodiscard]] std::optional<Word> atom(const std::string& name) const;
    [[nodiscard]] std::optional<Word> symbol_t() const noexcept { return symbol_t_; }
    // An exported symbol, and the file that defines a module.
    [[nodiscard]] std::optional<Word> exported(const std::string& name) const;
    [[nodiscard]] std::optional<std::string> module_file(const std::string& module) const;
    // The atom `#name` (`name` with its #), made in ROM of its own if the
    // machine lacks it, at `at` if given, else first fit (addendum §6.3).
    [[nodiscard]] std::expected<Word, LoadError> make_atom(const std::string& name,
                                                           std::optional<Raw> at = std::nullopt);
    // #:symbol_t, [#type_t, +1, #?, #?], made if the machine lacks it; at
    // `at` if given. Tests pin it, and atoms, with these.
    [[nodiscard]] std::expected<Word, LoadError> make_symbol_t(
        std::optional<Raw> at = std::nullopt);
    // The file whose ROM range holds the ROM pointer `w`.
    [[nodiscard]] const LoadedFile* file_at(Word w) const noexcept;
    // Whether the last collection found a word pointing into file `i` of
    // the load map.
    [[nodiscard]] bool marked(std::size_t i) const noexcept;

private:
    // The device keys a program gets: those its note lists, or with
    // grant_all every installed device.
    [[nodiscard]] std::vector<std::int64_t> grants_for(
        const std::optional<std::vector<std::int32_t>>& listed) const;
    // boot.md: a bootstrap actor with the behavior `beh`, sent the
    // dictionary of `grants` under the root sponsor.
    [[nodiscard]] std::expected<void, LoadError> boot(Word beh,
                                                      const std::vector<std::int64_t>& grants);
    // Loads one shared object and, first, the libraries it needs; returns
    // its index in the load map. `chain` holds the files being loaded, to
    // find cycles.
    [[nodiscard]] std::expected<std::size_t, LoadError> load_shared(
        std::span<const std::byte> file, const std::string& name, bool program,
        std::vector<std::string>& chain);
    [[nodiscard]] std::expected<Raw, LoadError> allocate_rom(Raw n, std::optional<Raw> at);
    // Gives the machine the ranges of the load map, sorted by base.
    void sync_ranges();
    // Unloads every shared object that the last collection did not mark and
    // that no remaining file needs, those that need others first; a static
    // image stays. Tag blocks and atoms stay too.
    void unload_unreached();
    void unload(const LoadedFile& f);
    // A tag block of an unloaded file that a file loading again gets back.
    [[nodiscard]] std::optional<Num> kept_tags(const elf::Symbol& sym) const;
    // Steps 8 and 9 of design §6.3 on the quads of a file at `base`.
    [[nodiscard]] std::expected<void, LoadError> relocate(const SharedFile& f, Raw base,
                                                          const std::map<std::string, Num>& tags,
                                                          std::vector<Quad>& quads,
                                                          const std::string& name) const;
    [[nodiscard]] std::expected<void, LoadError> validate(const SharedFile& f, Raw base,
                                                          const std::vector<Quad>& quads,
                                                          const std::string& name) const;
    // Places a tag block (addendum §6.2); returns its base.
    [[nodiscard]] std::expected<Num, LoadError> place_tags(const elf::Symbol& sym,
                                                           const std::string& file);

    Machine& m_;
    LoadOptions options_;
    std::vector<LoadedFile> map_;

    // Operating-system mode (design §6.2).
    RomAllocator rom_;
    std::map<std::string, std::string> modules_;  // module -> the file that defines it
    std::map<std::string, Word> symbols_;         // exported name -> word
    std::map<std::string, Num> tag_symbols_;      // exported tag block -> base
    std::map<std::string, Word> atoms_;           // "#name" -> its quad
    std::optional<Word> symbol_t_;                // #:symbol_t
    std::map<Num, TagBlock> tags_;                // by base
    // How to take back each change of the current load_program call, in
    // order (design §6.3: all or nothing).
    std::vector<std::function<void()>> undo_;
};

// Reads the quads of a segment, and checks that quads 0 to 15 equal the
// reserved ROM, that every word is a fixnum or a ROM pointer below `quads`,
// and that quad 16 is an instruction (design §5.1, step 4).
[[nodiscard]] std::expected<std::vector<Quad>, LoadError> read_image_quads(
    const Machine& m, std::span<const std::byte> file, const ImageLayout& layout);

}  // namespace ufork
