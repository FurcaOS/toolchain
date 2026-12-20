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

}  // namespace ufork::elf
