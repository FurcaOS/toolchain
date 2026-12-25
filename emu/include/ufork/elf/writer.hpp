// A writer for 64-bit Furca images and shared objects. Until the linker
// exists, only the tests use it (emulator design §11.2).
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "ufork/elf/dynamic.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/word.hpp"

namespace ufork::elf {

// A little-endian byte buffer.
class ByteWriter {
public:
    std::vector<std::byte> bytes;

    [[nodiscard]] std::size_t size() const noexcept { return bytes.size(); }
    void u8(std::uint64_t v) { put(v, 1); }
    void u16(std::uint64_t v) { put(v, 2); }
    void u32(std::uint64_t v) { put(v, 4); }
    void u64(std::uint64_t v) { put(v, 8); }
    void uleb(std::uint64_t v);
    void str(std::string_view s);   // the bytes of s, without a length or a NUL
    void fstr(std::string_view s);  // a `str` of base §3.4: uleb length, then the bytes
    void zeros(std::size_t n) { bytes.insert(bytes.end(), n, std::byte{0}); }
    void align(std::size_t a);
    void append(std::span<const std::byte> b) { bytes.insert(bytes.end(), b.begin(), b.end()); }
    void set_u64(std::size_t at, std::uint64_t v);

private:
    void put(std::uint64_t v, int n);
};

// A symbol of `.symtab` or `.dynsym`.
struct SymbolSpec {
    std::string name;
    std::uint64_t value = 0;
    std::uint64_t size = 0;
    std::uint8_t bind = STB_GLOBAL;
    std::uint8_t type = STT_FUNC;
    // For `.symtab`: SHN_UNDEF, SHN_ABS, SHN_UFORK_TAGS, or 0 for the ROM section.
    std::uint16_t shndx = 0;
};

struct ImageSpec {
    std::vector<Quad> rom;  // from quad 0, reserved quads included
    TargetNote target{.machine = MACHINE_OS, .profile = 0, .rom_capacity = 0xFFFF'FFFF};
    std::optional<std::vector<std::int32_t>> devices = std::vector<std::int32_t>{};
    std::optional<std::vector<std::byte>> build_id;  // a stand-in digest if not given
    std::vector<SymbolSpec> symbols;                 // .symtab and section headers if not empty
};

// Writes a static image (base §7): the ELF header, PT_LOAD and PT_NOTE, the
// segment at the next multiple of 32, then the notes, then with symbols the
// sections .symtab, .strtab, .shstrtab and the section header table.
[[nodiscard]] std::vector<std::byte> write_image(const ImageSpec& spec);

struct ModuleSpec {
    std::string name;
    Hash interface{};
    bool exported = false;
};

struct NeededSpec {
    std::string name;
    std::uint64_t library = 0;  // position among the DT_NEEDED entries
    Hash interface{};
};

struct RelaSpec {
    std::uint64_t offset = 0;
    std::uint32_t type = 0;
    std::uint32_t symbol = 0;  // 1-based index into DynamicSpec::dynsyms
    std::int64_t addend = 0;
};

struct DynamicSpec {
    std::vector<Quad> rom;  // from address 0, without reserved quads
    std::uint64_t entry = 0;
    bool program = true;              // DF_1_PIE
    std::vector<std::string> needed;  // DT_NEEDED
    std::optional<std::string> soname;
    std::vector<SymbolSpec> dynsyms;  // shndx 0 means the ROM section
    std::vector<RelaSpec> rela;
    std::vector<std::uint64_t> relative;  // offsets of words for .relr.dyn
    std::vector<ModuleSpec> modules;
    std::vector<NeededSpec> needed_modules;
    TargetNote target{.machine = MACHINE_OS, .profile = 0, .rom_capacity = 0};
    std::optional<std::vector<std::int32_t>> devices;  // programs only
    std::optional<std::vector<std::byte>> build_id;
    std::vector<SymbolSpec> symbols;  // .symtab and section headers if not empty
};

// Writes a shared object (addendum A §4): PT_LOAD R+X with the ROM from
// address 0, PT_LOAD R with .dynsym, .dynstr, .hash, .rela.dyn, .relr.dyn,
// .furca.modules, .furca.needed and .dynamic, then PT_DYNAMIC and PT_NOTE.
[[nodiscard]] std::vector<std::byte> write_shared_object(const DynamicSpec& spec);

// Encodes sorted, distinct, 8-aligned word offsets as DT_RELR entries.
[[nodiscard]] std::vector<std::uint64_t> encode_relr(std::span<const std::uint64_t> offsets);

// The bytes of a quad in a file: four little-endian words.
void put_quad(ByteWriter& w, const Quad& q);

// A deterministic 32-byte stand-in for the SHA-256 build id of base §7.3,
// over the given bytes. The loader only compares build ids.
[[nodiscard]] std::vector<std::byte> stand_in_digest(std::span<const std::byte> data);

}  // namespace ufork::elf
