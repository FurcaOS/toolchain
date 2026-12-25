#include "ufork/elf/writer.hpp"

namespace ufork::elf {

void ByteWriter::put(std::uint64_t v, int n) {
    for (int i = 0; i < n; ++i)
        bytes.push_back(static_cast<std::byte>((v >> (8 * i)) & 0xff));
}

void ByteWriter::uleb(std::uint64_t v) {
    do {
        std::uint64_t b = v & 0x7f;
        v >>= 7;
        if (v != 0) b |= 0x80;
        u8(b);
    } while (v != 0);
}

void ByteWriter::str(std::string_view s) {
    for (char c : s)
        bytes.push_back(static_cast<std::byte>(c));
}

void ByteWriter::fstr(std::string_view s) {
    uleb(s.size());
    str(s);
}

void ByteWriter::align(std::size_t a) {
    while (bytes.size() % a != 0)
        bytes.push_back(std::byte{0});
}

void ByteWriter::set_u64(std::size_t at, std::uint64_t v) {
    for (std::size_t i = 0; i < 8; ++i)
        bytes.at(at + i) = static_cast<std::byte>((v >> (8 * i)) & 0xff);
}

void put_quad(ByteWriter& w, const Quad& q) {
    for (const Word& word : q)
        w.u64(word.raw);
}

std::vector<std::byte> stand_in_digest(std::span<const std::byte> data) {
    // Four FNV-1a hashes with different offsets, 8 bytes each.
    std::vector<std::byte> out;
    for (std::uint64_t lane = 0; lane < 4; ++lane) {
        std::uint64_t h = 0xcbf29ce484222325ULL ^ (lane * 0x9e3779b97f4a7c15ULL);
        for (std::byte b : data) {
            h ^= std::to_integer<std::uint64_t>(b);
            h *= 0x100000001b3ULL;
        }
        for (int i = 0; i < 8; ++i)
            out.push_back(static_cast<std::byte>((h >> (8 * i)) & 0xff));
    }
    return out;
}

namespace {

void note(ByteWriter& w, std::string_view owner, std::uint32_t type,
          std::span<const std::byte> desc) {
    w.u32(owner.size() + 1);
    w.u32(desc.size());
    w.u32(type);
    w.str(owner);
    w.u8(0);
    w.align(4);
    w.append(desc);
    w.align(4);
}

void program_header(ByteWriter& w, std::uint32_t type, std::uint32_t flags, std::uint64_t offset,
                    std::uint64_t vaddr, std::uint64_t size, std::uint64_t align) {
    w.u32(type);
    w.u32(flags);
    w.u64(offset);
    w.u64(vaddr);
    w.u64(vaddr);
    w.u64(size);
    w.u64(size);
    w.u64(align);
}

void section_header(ByteWriter& w, std::uint32_t name, std::uint32_t type, std::uint64_t flags,
                    std::uint64_t addr, std::uint64_t offset, std::uint64_t size,
                    std::uint32_t link, std::uint32_t info, std::uint64_t align,
                    std::uint64_t entsize) {
    w.u32(name);
    w.u32(type);
    w.u64(flags);
    w.u64(addr);
    w.u64(offset);
    w.u64(size);
    w.u32(link);
    w.u32(info);
    w.u64(align);
    w.u64(entsize);
}

// Appends .symtab, .strtab and .shstrtab and the section header table, with
// the ROM segment as section 1, and sets e_shoff, e_shnum and e_shstrndx.
void append_symtab(ByteWriter& w, std::span<const SymbolSpec> symbols, std::uint64_t rom_off,
                   std::uint64_t rom_size, std::size_t shoff_at, std::size_t shnum_at) {
    // .strtab and .symtab
    ByteWriter strtab;
    strtab.u8(0);
    ByteWriter symtab;
    symtab.zeros(SYM_SIZE);
    for (const SymbolSpec& s : symbols) {
        symtab.u32(strtab.size());
        strtab.str(s.name);
        strtab.u8(0);
        symtab.u8(static_cast<std::uint64_t>((s.bind << 4) | s.type));
        symtab.u8(0);
        symtab.u16(s.shndx == 0 ? 1 : s.shndx);  // section 1 is .rom
        symtab.u64(s.value);
        symtab.u64(s.size);
    }
    ByteWriter shstrtab;
    shstrtab.u8(0);
    const auto name = [&](std::string_view n) {
        const auto at = static_cast<std::uint32_t>(shstrtab.size());
        shstrtab.str(n);
        shstrtab.u8(0);
        return at;
    };
    const std::uint32_t n_rom = name(".rom");
    const std::uint32_t n_symtab = name(".symtab");
    const std::uint32_t n_strtab = name(".strtab");
    const std::uint32_t n_shstrtab = name(".shstrtab");

    w.align(8);
    const std::uint64_t symtab_off = w.size();
    w.append(symtab.bytes);
    const std::uint64_t strtab_off = w.size();
    w.append(strtab.bytes);
    const std::uint64_t shstrtab_off = w.size();
    w.append(shstrtab.bytes);
    w.align(8);
    const std::uint64_t shoff = w.size();
    w.zeros(SHDR_SIZE);  // null section
    section_header(w, n_rom, SHT_PROGBITS, 0x6 /* AX */, 0, rom_off, rom_size, 0, 0, QUAD_SIZE, 0);
    section_header(w, n_symtab, SHT_SYMTAB, 0, 0, symtab_off, symtab.size(), 3, 1, 8, SYM_SIZE);
    section_header(w, n_strtab, SHT_STRTAB, 0, 0, strtab_off, strtab.size(), 0, 0, 1, 0);
    section_header(w, n_shstrtab, SHT_STRTAB, 0, 0, shstrtab_off, shstrtab.size(), 0, 0, 1, 0);
    w.set_u64(shoff_at, shoff);
    w.bytes[shnum_at] = std::byte{5};
    w.bytes[shnum_at + 2] = std::byte{4};
}

}  // namespace

std::vector<std::byte> write_image(const ImageSpec& spec) {
    ByteWriter seg;
    for (const Quad& q : spec.rom)
        put_quad(seg, q);

    // The Furca notes, whose descriptors the build id covers.
    ByteWriter target;
    target.u8(spec.target.machine);
    target.u8(spec.target.profile);
    target.u16(0);
    target.u32(spec.target.rom_capacity);
    ByteWriter devices;
    if (spec.devices) {
        for (std::int32_t k : *spec.devices)
            devices.u32(static_cast<std::uint32_t>(k));
    }
    std::vector<std::byte> id;
    if (spec.build_id) {
        id = *spec.build_id;
    } else {
        ByteWriter covered;
        covered.u8(ELFDATA2LSB);
        covered.u16(EM_UFORK);
        covered.u32(0);
        covered.append(target.bytes);
        covered.append(devices.bytes);
        covered.append(seg.bytes);
        id = stand_in_digest(covered.bytes);
    }
    ByteWriter notes;
    note(notes, "GNU", NT_GNU_BUILD_ID, id);
    note(notes, "Furca", NT_FURCA_TARGET, target.bytes);
    if (spec.devices) note(notes, "Furca", NT_FURCA_DEVICES, devices.bytes);

    constexpr std::uint64_t phoff = EHDR_SIZE;
    constexpr std::uint64_t seg_off =
        (phoff + std::uint64_t{2} * PHDR_SIZE + QUAD_SIZE - 1) / QUAD_SIZE * QUAD_SIZE;
    const std::uint64_t notes_off = seg_off + seg.size();

    ByteWriter w;
    // e_ident
    w.u8(0x7f);
    w.str("ELF");
    w.u8(ELFCLASS64);
    w.u8(ELFDATA2LSB);
    w.u8(EV_CURRENT);
    w.u8(ELFOSABI_NONE);
    w.zeros(8);
    w.u16(ET_EXEC);
    w.u16(EM_UFORK);
    w.u32(EV_CURRENT);
    w.u64(ROM_BASE_OFS * QUAD_SIZE);  // e_entry: the entry quad
    w.u64(phoff);
    const std::size_t shoff_at = w.size();
    w.u64(0);  // e_shoff, set below
    w.u32(0);  // e_flags
    w.u16(EHDR_SIZE);
    w.u16(PHDR_SIZE);
    w.u16(2);
    w.u16(SHDR_SIZE);
    const std::size_t shnum_at = w.size();
    w.u16(0);  // e_shnum, set below
    w.u16(0);  // e_shstrndx, set below
    program_header(w, PT_LOAD, PF_R | PF_X, seg_off, 0, seg.size(), QUAD_SIZE);
    program_header(w, PT_NOTE, PF_R, notes_off, 0, notes.size(), 4);
    w.zeros(seg_off - w.size());
    w.append(seg.bytes);
    w.append(notes.bytes);

    if (!spec.symbols.empty()) {
        append_symtab(w, spec.symbols, seg_off, seg.size(), shoff_at, shnum_at);
    }
    return std::move(w.bytes);
}

// The bytes that one bitmap of DT_RELR covers: 63 words.
constexpr std::uint64_t RELR_SPAN = std::uint64_t{63} * 8;

std::vector<std::uint64_t> encode_relr(std::span<const std::uint64_t> offsets) {
    std::vector<std::uint64_t> out;
    std::size_t i = 0;
    while (i < offsets.size()) {
        out.push_back(offsets[i]);
        std::uint64_t where = offsets[i] + 8;
        ++i;
        while (i < offsets.size() && offsets[i] >= where && offsets[i] < where + RELR_SPAN) {
            std::uint64_t bitmap = 1;
            while (i < offsets.size() && offsets[i] >= where && offsets[i] < where + RELR_SPAN) {
                bitmap |= std::uint64_t{1} << ((offsets[i] - where) / 8 + 1);
                ++i;
            }
            out.push_back(bitmap);
            where += RELR_SPAN;
        }
    }
    return out;
}

std::vector<std::byte> write_shared_object(const DynamicSpec& spec) {
    ByteWriter rom;
    for (const Quad& q : spec.rom)
        put_quad(rom, q);
    const std::uint64_t rom_size = rom.size();

    // The loader tables, at addresses from rom_size.
    ByteWriter t;
    const auto addr = [&] { return rom_size + t.size(); };

    ByteWriter dynstr;
    dynstr.u8(0);
    const auto intern = [&](std::string_view s) {
        const auto at = dynstr.size();
        dynstr.str(s);
        dynstr.u8(0);
        return at;
    };
    std::vector<std::uint64_t> needed_names;
    needed_names.reserve(spec.needed.size());
    for (const auto& n : spec.needed)
        needed_names.push_back(intern(n));
    const std::optional<std::uint64_t> soname =
        spec.soname ? std::optional{intern(*spec.soname)} : std::nullopt;

    const std::uint64_t symtab = addr();
    t.zeros(SYM_SIZE);
    for (const SymbolSpec& s : spec.dynsyms) {
        t.u32(intern(s.name));
        t.u8(static_cast<std::uint64_t>((s.bind << 4) | s.type));
        t.u8(0);
        t.u16(s.shndx == 0 && s.type != STT_UFORK_ATOM && s.type != STT_NOTYPE ? 1 : s.shndx);
        t.u64(s.value);
        t.u64(s.size);
    }
    const std::uint64_t strtab = addr();
    t.append(dynstr.bytes);
    t.align(8);
    const std::uint64_t hash = addr();
    const std::uint64_t nchain = spec.dynsyms.size() + 1;
    t.u32(1);  // nbucket
    t.u32(nchain);
    t.u32(nchain > 1 ? nchain - 1 : 0);  // bucket[0]: the last symbol
    t.u32(0);                            // chain[0]
    for (std::uint64_t i = 1; i < nchain; ++i)
        t.u32(i - 1);
    t.align(8);
    const std::uint64_t rela = addr();
    for (const RelaSpec& r : spec.rela) {
        t.u64(r.offset);
        t.u64((std::uint64_t{r.symbol} << 32) | r.type);
        t.u64(static_cast<std::uint64_t>(r.addend));
    }
    const std::uint64_t relr = addr();
    const auto relr_entries = encode_relr(spec.relative);
    for (std::uint64_t e : relr_entries)
        t.u64(e);
    const std::uint64_t modules = addr();
    ByteWriter m;
    m.uleb(spec.modules.size());
    for (const ModuleSpec& e : spec.modules) {
        m.fstr(e.name);
        m.append(e.interface);
        m.u8(e.exported ? 1 : 0);
    }
    t.append(m.bytes);
    const std::uint64_t needed = addr();
    ByteWriter n;
    n.uleb(spec.needed_modules.size());
    for (const NeededSpec& e : spec.needed_modules) {
        n.fstr(e.name);
        n.uleb(e.library);
        n.append(e.interface);
    }
    t.append(n.bytes);
    t.align(8);
    const std::uint64_t dynamic = addr();
    const auto entry = [&](std::int64_t tag, std::uint64_t v) {
        t.u64(static_cast<std::uint64_t>(tag));
        t.u64(v);
    };
    for (std::uint64_t name : needed_names)
        entry(DT_NEEDED, name);
    if (soname) entry(DT_SONAME, *soname);
    entry(DT_HASH, hash);
    entry(DT_SYMTAB, symtab);
    entry(DT_STRTAB, strtab);
    entry(DT_STRSZ, dynstr.size());
    entry(DT_SYMENT, SYM_SIZE);
    entry(DT_RELA, rela);
    entry(DT_RELASZ, spec.rela.size() * RELA_SIZE);
    entry(DT_RELAENT, RELA_SIZE);
    entry(DT_RELR, relr);
    entry(DT_RELRSZ, relr_entries.size() * WORD_SIZE);
    entry(DT_RELRENT, WORD_SIZE);
    entry(DT_FLAGS, DF_BIND_NOW | DF_TEXTREL);
    entry(DT_FLAGS_1, DF_1_NOW | (spec.program ? DF_1_PIE : 0));
    entry(DT_UFORK_MODULES, modules);
    entry(DT_UFORK_MODULESSZ, m.size());
    entry(DT_UFORK_NEEDED, needed);
    entry(DT_UFORK_NEEDEDSZ, n.size());
    entry(DT_NULL, 0);
    const std::uint64_t dynamic_size = rom_size + t.size() - dynamic;

    // Notes.
    ByteWriter target;
    target.u8(spec.target.machine);
    target.u8(spec.target.profile);
    target.u16(0);
    target.u32(spec.target.rom_capacity);
    ByteWriter devices;
    if (spec.devices) {
        for (std::int32_t k : *spec.devices)
            devices.u32(static_cast<std::uint32_t>(k));
    }
    std::vector<std::byte> id;
    if (spec.build_id) {
        id = *spec.build_id;
    } else {
        ByteWriter covered;
        covered.u8(ELFDATA2LSB);
        covered.u16(EM_UFORK);
        covered.u32(0);
        covered.u16(ET_DYN);
        covered.u64(spec.entry);
        covered.append(target.bytes);
        covered.append(devices.bytes);
        covered.append(rom.bytes);
        covered.append(t.bytes);
        id = stand_in_digest(covered.bytes);
    }
    ByteWriter notes;
    note(notes, "GNU", NT_GNU_BUILD_ID, id);
    note(notes, "Furca", NT_FURCA_TARGET, target.bytes);
    if (spec.devices) note(notes, "Furca", NT_FURCA_DEVICES, devices.bytes);

    constexpr std::uint64_t phnum = 4;
    constexpr std::uint64_t rom_off =
        (EHDR_SIZE + phnum * PHDR_SIZE + QUAD_SIZE - 1) / QUAD_SIZE * QUAD_SIZE;
    const std::uint64_t tables_off = rom_off + rom_size;
    const std::uint64_t notes_off = tables_off + t.size();

    ByteWriter w;
    w.u8(0x7f);
    w.str("ELF");
    w.u8(ELFCLASS64);
    w.u8(ELFDATA2LSB);
    w.u8(EV_CURRENT);
    w.u8(ELFOSABI_NONE);
    w.zeros(8);
    w.u16(ET_DYN);
    w.u16(EM_UFORK);
    w.u32(EV_CURRENT);
    w.u64(spec.entry);
    w.u64(EHDR_SIZE);
    const std::size_t shoff_at = w.size();
    w.u64(0);  // e_shoff, set with .symtab
    w.u32(0);
    w.u16(EHDR_SIZE);
    w.u16(PHDR_SIZE);
    w.u16(phnum);
    w.u16(SHDR_SIZE);
    const std::size_t shnum_at = w.size();
    w.u16(0);
    w.u16(0);
    program_header(w, PT_LOAD, PF_R | PF_X, rom_off, 0, rom_size, QUAD_SIZE);
    program_header(w, PT_LOAD, PF_R, tables_off, rom_size, t.size(), QUAD_SIZE);
    program_header(w, PT_DYNAMIC, PF_R, tables_off + (dynamic - rom_size), dynamic, dynamic_size,
                   8);
    program_header(w, PT_NOTE, PF_R, notes_off, 0, notes.size(), 4);
    w.zeros(rom_off - w.size());
    w.append(rom.bytes);
    w.append(t.bytes);
    w.append(notes.bytes);
    if (!spec.symbols.empty())
        append_symtab(w, spec.symbols, rom_off, rom_size, shoff_at, shnum_at);
    return std::move(w.bytes);
}

}  // namespace ufork::elf
