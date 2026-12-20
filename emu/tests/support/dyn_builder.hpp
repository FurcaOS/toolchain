// Builds minimal 64-bit ET_DYN files for the reader's tests: a ROM segment
// of quads, a segment of loader tables, and the dynamic section.
#pragma once

#include <cstdint>
#include <string_view>
#include <utility>
#include <vector>

#include "support/byte_buffer.hpp"

namespace test {

struct DynFile {
    ByteBuffer file;
    std::uint64_t tables_vaddr;   // the address of the loader-table segment
    std::uint64_t tables_offset;  // its file offset
};

// `rom_quads` quads of zeros; `tables` holds the loader tables at addresses
// from `tables_vaddr`, which the dynamic entries refer to; the dynamic
// section follows the tables, terminated by DT_NULL.
class DynBuilder {
public:
    std::uint64_t rom_quads = 1;
    std::uint64_t entry = 0;
    ByteBuffer tables;
    std::vector<std::pair<std::int64_t, std::uint64_t>> dynamic;

    [[nodiscard]] std::uint64_t tables_vaddr() const { return rom_quads * 32; }
    // The address that the next byte appended to `tables` will have.
    [[nodiscard]] std::uint64_t here() const { return tables_vaddr() + tables.size(); }

    [[nodiscard]] DynFile build() const {
        ByteBuffer b = elf_header(3, entry, 3);  // ET_DYN, PT_LOAD x2 + PT_DYNAMIC
        const std::uint64_t rom_off = 0x100;
        const std::uint64_t rom_size = rom_quads * 32;
        const std::uint64_t tab_off = rom_off + rom_size;
        ByteBuffer t = tables;
        t.align(8);
        const std::uint64_t dyn_at = t.size();
        for (const auto& [tag, val] : dynamic) {
            t.u64(static_cast<std::uint64_t>(tag));
            t.u64(val);
        }
        t.u64(0);
        t.u64(0);
        const std::uint64_t vaddr = tables_vaddr();
        program_header(b, 1, 5, rom_off, 0, rom_size, 32);      // PT_LOAD R+X
        program_header(b, 1, 4, tab_off, vaddr, t.size(), 32);  // PT_LOAD R
        program_header(b, 2, 4, tab_off + dyn_at, vaddr + dyn_at, t.size() - dyn_at, 8);
        b.zeros(rom_off - b.size());
        b.zeros(rom_size);
        b.append(t.span());
        return DynFile{std::move(b), vaddr, tab_off};
    }
};

}  // namespace test

namespace test {

inline void uleb(ByteBuffer& b, std::uint64_t v) {
    do {
        std::uint8_t byte = v & 0x7f;
        v >>= 7;
        if (v != 0) byte |= 0x80;
        b.u8(byte);
    } while (v != 0);
}

inline void fstr(ByteBuffer& b, std::string_view s) {
    uleb(b, s.size());
    b.str(s);
}

inline void dynsym(ByteBuffer& b, std::uint32_t name, std::uint8_t bind, std::uint8_t type,
                   std::uint16_t shndx, std::uint64_t value) {
    b.u32(name);
    b.u8(static_cast<std::uint8_t>((bind << 4) | type));
    b.u8(0);
    b.u16(shndx);
    b.u64(value);
    b.u64(0);
}

}  // namespace test
