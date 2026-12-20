// Symbol tables: `.symtab`, found through the section headers, and the
// symbol entries that `.dynsym` shares with it.
#pragma once

#include <cstdint>
#include <expected>
#include <optional>
#include <string>
#include <vector>

#include "ufork/elf/elf.hpp"

namespace ufork::elf {

struct SectionHeader {
    std::uint32_t name;
    std::uint32_t type;
    std::uint64_t flags;
    std::uint64_t addr;
    std::uint64_t offset;
    std::uint64_t size;
    std::uint32_t link;
    std::uint32_t info;
    std::uint64_t addralign;
    std::uint64_t entsize;
};

struct Symbol {
    std::string name;
    std::uint64_t value;
    std::uint64_t size;
    std::uint8_t bind;  // STB_*
    std::uint8_t type;  // STT_*
    std::uint16_t shndx;
};

// Reads the section header table; an empty vector if the file has none.
[[nodiscard]] std::expected<std::vector<SectionHeader>, LoadError> read_section_headers(
    const ByteReader& file, const Header& header);

// Reads a symbol table of SYM_SIZE entries with its string table. `what`
// names the table in errors. Entry 0, the null symbol, is skipped.
[[nodiscard]] std::expected<std::vector<Symbol>, LoadError> read_symbol_table(
    Bytes table, Bytes strings, std::uint64_t file_offset, std::string_view what);

// A name in a string table, which must be NUL-terminated within the table.
[[nodiscard]] std::expected<std::string, LoadError> read_string(Bytes strings, std::uint64_t index,
                                                                std::uint64_t file_offset,
                                                                std::string_view what);

// The symbols of `.symtab` for reports, by address.
class SymbolMap {
public:
    SymbolMap() = default;
    explicit SymbolMap(std::vector<Symbol> symbols);

    struct Hit {
        std::string name;
        std::uint64_t offset;  // the address minus the symbol's value
    };

    // The nearest symbol at or before `address` that names code or data
    // (not sections or files); nothing if there is none.
    [[nodiscard]] std::optional<Hit> nearest(std::uint64_t address) const;
    [[nodiscard]] bool empty() const noexcept { return symbols_.empty(); }
    [[nodiscard]] const std::vector<Symbol>& symbols() const noexcept { return symbols_; }

private:
    std::vector<Symbol> symbols_;  // sorted by value
};

// Reads `.symtab`; an empty map for a file without section headers or
// without `.symtab`.
[[nodiscard]] std::expected<SymbolMap, LoadError> read_static_symbols(const ByteReader& file,
                                                                      const Header& header);

}  // namespace ufork::elf
