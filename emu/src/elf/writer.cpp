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
        (phoff + 2 * PHDR_SIZE + QUAD_SIZE - 1) / QUAD_SIZE * QUAD_SIZE;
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
        // .strtab and .symtab
        ByteWriter strtab;
        strtab.u8(0);
        ByteWriter symtab;
        symtab.zeros(SYM_SIZE);
        for (const SymbolSpec& s : spec.symbols) {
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
        section_header(w, n_rom, SHT_PROGBITS, 0x6 /* AX */, 0, seg_off, seg.size(), 0, 0,
                       QUAD_SIZE, 0);
        section_header(w, n_symtab, SHT_SYMTAB, 0, 0, symtab_off, symtab.size(), 3, 1, 8, SYM_SIZE);
        section_header(w, n_strtab, SHT_STRTAB, 0, 0, strtab_off, strtab.size(), 0, 0, 1, 0);
        section_header(w, n_shstrtab, SHT_STRTAB, 0, 0, shstrtab_off, shstrtab.size(), 0, 0, 1, 0);
        w.set_u64(shoff_at, shoff);
        w.bytes[shnum_at] = std::byte{5};
        w.bytes[shnum_at + 2] = std::byte{4};
    }
    return std::move(w.bytes);
}

}  // namespace ufork::elf
