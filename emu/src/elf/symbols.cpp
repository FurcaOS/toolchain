#include "ufork/elf/symbols.hpp"

#include <algorithm>

namespace ufork::elf {

namespace {

std::unexpected<LoadError> symbol_error(std::string message, std::uint64_t offset) {
    return std::unexpected(LoadError{LoadErrorKind::symbol, std::move(message), offset});
}

}  // namespace

std::expected<std::vector<SectionHeader>, LoadError> read_section_headers(const ByteReader& file,
                                                                          const Header& header) {
    std::vector<SectionHeader> result;
    if (header.shoff == 0 || header.shnum == 0) return result;
    auto table = file.range(header.shoff, std::uint64_t{header.shnum} * SHDR_SIZE,
                            "the section header table");
    if (!table) return std::unexpected(table.error());
    result.reserve(header.shnum);
    for (std::size_t i = 0; i < header.shnum; ++i) {
        const Bytes s = table->subspan(i * SHDR_SIZE, SHDR_SIZE);
        const auto u32 = [&](std::size_t o) {
            return ByteReader::load_le<std::uint32_t>(s.subspan(o));
        };
        const auto u64 = [&](std::size_t o) {
            return ByteReader::load_le<std::uint64_t>(s.subspan(o));
        };
        result.push_back(SectionHeader{.name = u32(0),
                                       .type = u32(4),
                                       .flags = u64(8),
                                       .addr = u64(16),
                                       .offset = u64(24),
                                       .size = u64(32),
                                       .link = u32(40),
                                       .info = u32(44),
                                       .addralign = u64(48),
                                       .entsize = u64(56)});
    }
    return result;
}

std::expected<std::string, LoadError> read_string(Bytes strings, std::uint64_t index,
                                                  std::uint64_t file_offset,
                                                  std::string_view what) {
    if (index >= strings.size()) {
        return symbol_error(std::string{what} + ": a name lies outside its string table",
                            file_offset);
    }
    const auto begin = strings.begin() + static_cast<std::ptrdiff_t>(index);
    const auto end = std::find(begin, strings.end(), std::byte{0});
    if (end == strings.end()) {
        return symbol_error(std::string{what} + ": a name is not terminated in its string table",
                            file_offset);
    }
    std::string s;
    s.reserve(static_cast<std::size_t>(end - begin));
    for (auto it = begin; it != end; ++it)
        s.push_back(static_cast<char>(*it));
    return s;
}

std::expected<std::vector<Symbol>, LoadError> read_symbol_table(Bytes table, Bytes strings,
                                                                std::uint64_t file_offset,
                                                                std::string_view what) {
    if (table.size() % SYM_SIZE != 0) {
        return symbol_error(std::string{what} + " has a size that is not a multiple of 24",
                            file_offset);
    }
    std::vector<Symbol> result;
    for (std::size_t i = 1; i < table.size() / SYM_SIZE; ++i) {
        const Bytes e = table.subspan(i * SYM_SIZE, SYM_SIZE);
        const std::uint64_t at = file_offset + i * SYM_SIZE;
        auto name = read_string(strings, ByteReader::load_le<std::uint32_t>(e), at, what);
        if (!name) return std::unexpected(name.error());
        const auto info = std::to_integer<std::uint8_t>(e[4]);
        result.push_back(Symbol{
            .name = std::move(*name),
            .value = ByteReader::load_le<std::uint64_t>(e.subspan(8)),
            .size = ByteReader::load_le<std::uint64_t>(e.subspan(16)),
            .bind = static_cast<std::uint8_t>(info >> 4),
            .type = static_cast<std::uint8_t>(info & 0xf),
            .shndx = ByteReader::load_le<std::uint16_t>(e.subspan(6)),
        });
    }
    return result;
}

SymbolMap::SymbolMap(std::vector<Symbol> symbols) {
    for (auto& s : symbols) {
        const bool names_code_or_data =
            s.type == STT_FUNC || s.type == STT_OBJECT || s.type == STT_NOTYPE;
        if (names_code_or_data && s.shndx != SHN_UNDEF && s.shndx != SHN_ABS && !s.name.empty()) {
            symbols_.push_back(std::move(s));
        }
    }
    std::ranges::stable_sort(symbols_, {}, &Symbol::value);
}

std::optional<SymbolMap::Hit> SymbolMap::nearest(std::uint64_t address) const {
    auto it = std::ranges::upper_bound(symbols_, address, {}, &Symbol::value);
    if (it == symbols_.begin()) return std::nullopt;
    const Symbol& s = *std::prev(it);
    return Hit{s.name, address - s.value};
}

std::expected<SymbolMap, LoadError> read_static_symbols(const ByteReader& file,
                                                        const Header& header) {
    auto sections = read_section_headers(file, header);
    if (!sections) return std::unexpected(sections.error());
    for (const SectionHeader& s : *sections) {
        if (s.type != SHT_SYMTAB) continue;
        if (s.link >= sections->size()) {
            return symbol_error(".symtab links to a string table that does not exist", s.offset);
        }
        const SectionHeader& str = (*sections)[s.link];
        auto table = file.range(s.offset, s.size, ".symtab");
        if (!table) return std::unexpected(table.error());
        auto strings = file.range(str.offset, str.size, "the string table of .symtab");
        if (!strings) return std::unexpected(strings.error());
        auto symbols = read_symbol_table(*table, *strings, s.offset, ".symtab");
        if (!symbols) return std::unexpected(symbols.error());
        return SymbolMap{std::move(*symbols)};
    }
    return SymbolMap{};
}

}  // namespace ufork::elf
