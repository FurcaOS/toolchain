// The dynamic section of a shared object and the tables it points to
// (addendum A §5 to §8).
#pragma once

#include <array>
#include <cstdint>
#include <expected>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "ufork/elf/elf.hpp"
#include "ufork/elf/symbols.hpp"

namespace ufork::elf {

using Hash = std::array<std::byte, 32>;

struct Relocation {
    std::uint64_t offset;  // the address of the word, relative to 0
    std::uint32_t type;    // R_UFORK_*
    std::uint32_t symbol;  // index into .dynsym, 0 for none
    std::int64_t addend;
};

struct ModuleEntry {  // .furca.modules (addendum §8.1)
    std::string name;
    Hash interface;
    bool exported;
};

struct NeededModule {  // .furca.needed (addendum §8.2)
    std::string name;
    std::uint64_t library;  // position among the DT_NEEDED entries
    Hash interface;
};

// A table that the dynamic section points to: its address and size, and the
// file offset where it lies.
struct Table {
    std::uint64_t addr = 0;
    std::uint64_t size = 0;
    std::uint64_t file_offset = 0;
    bool present = false;
};

struct Dynamic {
    std::vector<std::pair<std::int64_t, std::uint64_t>> entries;  // in file order, without DT_NULL
    std::vector<std::string> needed;                              // DT_NEEDED names, in order
    std::optional<std::string> soname;
    std::uint64_t flags = 0;    // DT_FLAGS
    std::uint64_t flags_1 = 0;  // DT_FLAGS_1

    ProgramHeader table_segment{};  // the loadable segment without PF_X
    Table strtab, symtab, hash, rela, relr, modules, needed_modules;
    std::uint64_t syment = 0, relaent = 0, relrent = 0;

    // Filled in by read_dynamic_tables.
    std::vector<Symbol> symbols;  // .dynsym, entry 0 (the null symbol) left out
    std::vector<Relocation> relocations;
    std::vector<std::uint64_t> relr_entries;  // the raw entries of .relr.dyn
    std::vector<ModuleEntry> module_entries;
    std::vector<NeededModule> needed_entries;

    [[nodiscard]] bool is_program() const noexcept { return (flags_1 & DF_1_PIE) != 0; }
};

// Reads the PT_DYNAMIC segment and locates the tables it points to, each of
// which must lie inside the loadable segment without PF_X. Reads the
// DT_NEEDED and DT_SONAME names.
[[nodiscard]] std::expected<Dynamic, LoadError> read_dynamic(
    const ByteReader& file, const std::vector<ProgramHeader>& segments);

// Reads .dynsym, .rela.dyn, .relr.dyn, .furca.modules and .furca.needed.
[[nodiscard]] std::expected<void, LoadError> read_dynamic_tables(const ByteReader& file,
                                                                 Dynamic& dynamic);

[[nodiscard]] constexpr std::string_view dynamic_tag_name(std::int64_t tag) noexcept {
    switch (tag) {
        case DT_NEEDED:
            return "DT_NEEDED";
        case DT_HASH:
            return "DT_HASH";
        case DT_STRTAB:
            return "DT_STRTAB";
        case DT_SYMTAB:
            return "DT_SYMTAB";
        case DT_RELA:
            return "DT_RELA";
        case DT_RELASZ:
            return "DT_RELASZ";
        case DT_RELAENT:
            return "DT_RELAENT";
        case DT_STRSZ:
            return "DT_STRSZ";
        case DT_SYMENT:
            return "DT_SYMENT";
        case DT_SONAME:
            return "DT_SONAME";
        case DT_FLAGS:
            return "DT_FLAGS";
        case DT_RELRSZ:
            return "DT_RELRSZ";
        case DT_RELR:
            return "DT_RELR";
        case DT_RELRENT:
            return "DT_RELRENT";
        case DT_FLAGS_1:
            return "DT_FLAGS_1";
        case DT_UFORK_MODULES:
            return "DT_UFORK_MODULES";
        case DT_UFORK_MODULESSZ:
            return "DT_UFORK_MODULESSZ";
        case DT_UFORK_NEEDED:
            return "DT_UFORK_NEEDED";
        case DT_UFORK_NEEDEDSZ:
            return "DT_UFORK_NEEDEDSZ";
        default:
            return "DT_?";
    }
}

}  // namespace ufork::elf
