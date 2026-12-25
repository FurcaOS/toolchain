#include "ufork/elf/dynamic.hpp"

#include <string>

namespace ufork::elf {

namespace {

std::unexpected<LoadError> dynamic_error(std::string message, std::uint64_t offset) {
    return std::unexpected(LoadError{LoadErrorKind::dynamic, std::move(message), offset});
}

}  // namespace

std::expected<Dynamic, LoadError> read_dynamic(const ByteReader& file,
                                               const std::vector<ProgramHeader>& segments) {
    const ProgramHeader* dyn_segment = nullptr;
    const ProgramHeader* tables = nullptr;
    for (const ProgramHeader& p : segments) {
        if (p.type == PT_DYNAMIC) dyn_segment = &p;
        if (p.type == PT_LOAD && (p.flags & PF_X) == 0) tables = &p;
    }
    if (dyn_segment == nullptr) return dynamic_error("the file has no PT_DYNAMIC segment", 0);
    if (tables == nullptr) {
        return dynamic_error("the file has no loadable segment for the loader's tables", 0);
    }

    auto raw = file.range(dyn_segment->offset, dyn_segment->filesz, "the dynamic section");
    if (!raw) return std::unexpected(raw.error());
    Dynamic d;
    d.table_segment = *tables;
    bool terminated = false;
    for (std::size_t o = 0; o + DYN_SIZE <= raw->size(); o += DYN_SIZE) {
        const auto tag =
            static_cast<std::int64_t>(ByteReader::load_le<std::uint64_t>(raw->subspan(o)));
        const auto val = ByteReader::load_le<std::uint64_t>(raw->subspan(o + 8));
        if (tag == DT_NULL) {
            terminated = true;
            break;
        }
        d.entries.emplace_back(tag, val);
    }
    if (!terminated) {
        return dynamic_error("the dynamic section has no DT_NULL entry", dyn_segment->offset);
    }

    const auto value = [&](std::int64_t tag) -> std::optional<std::uint64_t> {
        for (const auto& [t, v] : d.entries) {
            if (t == tag) return v;
        }
        return std::nullopt;
    };
    // A table at the address of `addr_tag`, `size` bytes long, which must lie
    // inside the loader-table segment.
    const auto locate = [&](std::int64_t addr_tag, std::uint64_t size,
                            Table& t) -> std::expected<void, LoadError> {
        const auto addr = value(addr_tag);
        if (!addr) return {};
        const std::uint64_t where = dyn_segment->offset;
        if (*addr < tables->vaddr || !in_bounds(*addr - tables->vaddr, size, tables->filesz)) {
            return dynamic_error(std::string{dynamic_tag_name(addr_tag)} +
                                     " points outside the segment of the loader's tables",
                                 where);
        }
        t = Table{.addr = *addr,
                  .size = size,
                  .file_offset = tables->offset + (*addr - tables->vaddr),
                  .present = true};
        return {};
    };

    d.flags = value(DT_FLAGS).value_or(0);
    d.flags_1 = value(DT_FLAGS_1).value_or(0);
    d.syment = value(DT_SYMENT).value_or(SYM_SIZE);
    d.relaent = value(DT_RELAENT).value_or(RELA_SIZE);
    d.relrent = value(DT_RELRENT).value_or(WORD_SIZE);
    if (d.syment != SYM_SIZE) return dynamic_error("DT_SYMENT is not 24", dyn_segment->offset);
    if (d.relaent != RELA_SIZE) return dynamic_error("DT_RELAENT is not 24", dyn_segment->offset);
    if (d.relrent != WORD_SIZE) return dynamic_error("DT_RELRENT is not 8", dyn_segment->offset);

    for (auto r :
         {locate(DT_STRTAB, value(DT_STRSZ).value_or(0), d.strtab), locate(DT_HASH, 8, d.hash),
          locate(DT_SYMTAB, 0, d.symtab), locate(DT_RELA, value(DT_RELASZ).value_or(0), d.rela),
          locate(DT_RELR, value(DT_RELRSZ).value_or(0), d.relr),
          locate(DT_UFORK_MODULES, value(DT_UFORK_MODULESSZ).value_or(0), d.modules),
          locate(DT_UFORK_NEEDED, value(DT_UFORK_NEEDEDSZ).value_or(0), d.needed_modules)}) {
        if (!r) return std::unexpected(r.error());
    }
    if (!d.strtab.present) return dynamic_error("the file has no DT_STRTAB", dyn_segment->offset);

    auto strings = file.range(d.strtab.file_offset, d.strtab.size, "the dynamic string table");
    if (!strings) return std::unexpected(strings.error());
    for (const auto& [tag, val] : d.entries) {
        if (tag != DT_NEEDED && tag != DT_SONAME) continue;
        auto name = read_string(*strings, val, dyn_segment->offset, dynamic_tag_name(tag));
        if (!name) return std::unexpected(name.error());
        if (tag == DT_NEEDED) {
            d.needed.push_back(std::move(*name));
        } else {
            d.soname = std::move(*name);
        }
    }
    return d;
}

namespace {

// Reads the fields of the Furca tables (base §3.4): u8, uleb, str and hash.
class FieldReader {
public:
    FieldReader(Bytes bytes, std::uint64_t file_offset, std::string_view what)
        : bytes_{bytes}, file_offset_{file_offset}, what_{what} {}

    [[nodiscard]] bool at_end() const { return pos_ == bytes_.size(); }

    std::expected<std::uint8_t, LoadError> u8() {
        if (pos_ >= bytes_.size()) return overrun();
        return std::to_integer<std::uint8_t>(bytes_[pos_++]);
    }

    std::expected<std::uint64_t, LoadError> uleb() {
        std::uint64_t v = 0;
        for (unsigned shift = 0;; shift += 7) {
            if (pos_ >= bytes_.size()) return overrun();
            const auto b = std::to_integer<std::uint8_t>(bytes_[pos_++]);
            if (shift >= 64 || (shift == 63 && (b & 0x7e) != 0)) {
                return dynamic_error(std::string{what_} + ": a uleb overflows 64 bits",
                                     file_offset_ + pos_);
            }
            v |= std::uint64_t{b & 0x7fu} << shift;
            if ((b & 0x80) == 0) return v;
        }
    }

    std::expected<std::string, LoadError> str() {
        auto n = uleb();
        if (!n) return std::unexpected(n.error());
        if (!in_bounds(pos_, *n, bytes_.size())) return overrun();
        std::string s;
        for (std::uint64_t i = 0; i < *n; ++i)
            s.push_back(static_cast<char>(bytes_[pos_ + i]));
        pos_ += *n;
        return s;
    }

    std::expected<Hash, LoadError> hash() {
        if (!in_bounds(pos_, 32, bytes_.size())) return overrun();
        Hash h{};
        for (std::size_t i = 0; i < 32; ++i)
            h[i] = bytes_[pos_ + i];
        pos_ += 32;
        return h;
    }

private:
    std::unexpected<LoadError> overrun() const {
        return dynamic_error(std::string{what_} + " ends in the middle of an entry",
                             file_offset_ + pos_);
    }

    Bytes bytes_;
    std::uint64_t file_offset_;
    std::string_view what_;
    std::size_t pos_ = 0;
};

// Declares `var` and returns from the function, which only a macro can do.
// NOLINTBEGIN(cppcoreguidelines-macro-usage, bugprone-macro-parentheses)
#define TRY(var, expr) \
    auto var = (expr); \
    if (!var) return std::unexpected(std::move(var).error())
// NOLINTEND(cppcoreguidelines-macro-usage, bugprone-macro-parentheses)

std::expected<Bytes, LoadError> table_bytes(const ByteReader& file, const Dynamic& d,
                                            const Table& t, std::uint64_t size,
                                            std::string_view what) {
    const ProgramHeader& seg = d.table_segment;
    if (!in_bounds(t.addr - seg.vaddr, size, seg.filesz)) {
        return dynamic_error(
            std::string{what} + " extends past the end of the segment of the loader's tables",
            t.file_offset);
    }
    return file.range(t.file_offset, size, what);
}

}  // namespace

std::expected<void, LoadError> read_dynamic_tables(const ByteReader& file, Dynamic& d) {
    TRY(strings, file.range(d.strtab.file_offset, d.strtab.size, "the dynamic string table"));

    // .dynsym: its length is the nchain of the gABI hash table.
    if (d.symtab.present) {
        if (!d.hash.present) {
            return dynamic_error("the file has DT_SYMTAB but no DT_HASH", d.symtab.file_offset);
        }
        TRY(head, table_bytes(file, d, d.hash, 8, "the hash table"));
        const auto nbucket = ByteReader::load_le<std::uint32_t>(*head);
        const auto nchain = ByteReader::load_le<std::uint32_t>(head->subspan(4));
        TRY(hash_all, table_bytes(file, d, d.hash, 8 + 4 * (std::uint64_t{nbucket} + nchain),
                                  "the hash table"));
        TRY(table, table_bytes(file, d, d.symtab, std::uint64_t{nchain} * SYM_SIZE, ".dynsym"));
        TRY(symbols, read_symbol_table(*table, *strings, d.symtab.file_offset, ".dynsym"));
        d.symbols = std::move(*symbols);
        d.symtab.size = std::uint64_t{nchain} * SYM_SIZE;
    }

    if (d.rela.present) {
        if (d.rela.size % RELA_SIZE != 0) {
            return dynamic_error("DT_RELASZ is not a multiple of 24", d.rela.file_offset);
        }
        TRY(table, table_bytes(file, d, d.rela, d.rela.size, ".rela.dyn"));
        for (std::size_t o = 0; o < table->size(); o += RELA_SIZE) {
            const auto info = ByteReader::load_le<std::uint64_t>(table->subspan(o + 8));
            const Relocation r{
                .offset = ByteReader::load_le<std::uint64_t>(table->subspan(o)),
                .type = static_cast<std::uint32_t>(info & 0xffff'ffff),
                .symbol = static_cast<std::uint32_t>(info >> 32),
                .addend = static_cast<std::int64_t>(
                    ByteReader::load_le<std::uint64_t>(table->subspan(o + 16))),
            };
            if (r.symbol > d.symbols.size()) {
                return dynamic_error(".rela.dyn refers to a symbol that .dynsym lacks",
                                     d.rela.file_offset + o);
            }
            d.relocations.push_back(r);
        }
    }

    if (d.relr.present) {
        if (d.relr.size % WORD_SIZE != 0) {
            return dynamic_error("DT_RELRSZ is not a multiple of 8", d.relr.file_offset);
        }
        TRY(table, table_bytes(file, d, d.relr, d.relr.size, ".relr.dyn"));
        for (std::size_t o = 0; o < table->size(); o += WORD_SIZE) {
            d.relr_entries.push_back(ByteReader::load_le<std::uint64_t>(table->subspan(o)));
        }
    }

    if (d.modules.present) {
        TRY(table, table_bytes(file, d, d.modules, d.modules.size, ".furca.modules"));
        FieldReader f{*table, d.modules.file_offset, ".furca.modules"};
        TRY(count, f.uleb());
        for (std::uint64_t i = 0; i < *count; ++i) {
            TRY(name, f.str());
            TRY(hash, f.hash());
            TRY(exported, f.u8());
            d.module_entries.push_back(ModuleEntry{std::move(*name), *hash, *exported != 0});
        }
    }

    if (d.needed_modules.present) {
        TRY(table, table_bytes(file, d, d.needed_modules, d.needed_modules.size, ".furca.needed"));
        FieldReader f{*table, d.needed_modules.file_offset, ".furca.needed"};
        TRY(count, f.uleb());
        for (std::uint64_t i = 0; i < *count; ++i) {
            TRY(name, f.str());
            TRY(library, f.uleb());
            TRY(hash, f.hash());
            if (*library >= d.needed.size()) {
                return dynamic_error(".furca.needed names a library that DT_NEEDED lacks",
                                     d.needed_modules.file_offset);
            }
            d.needed_entries.push_back(NeededModule{std::move(*name), *library, *hash});
        }
    }
    return {};
}

#undef TRY

}  // namespace ufork::elf
