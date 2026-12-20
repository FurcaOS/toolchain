// A growable little-endian byte buffer for building test files.
#pragma once

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <span>
#include <string_view>
#include <vector>

namespace test {

class ByteBuffer {
public:
    std::vector<std::byte> bytes;

    [[nodiscard]] std::size_t size() const { return bytes.size(); }
    [[nodiscard]] std::span<const std::byte> span() const { return bytes; }

    void u8(std::uint64_t v) { put(v, 1); }
    void u16(std::uint64_t v) { put(v, 2); }
    void u32(std::uint64_t v) { put(v, 4); }
    void u64(std::uint64_t v) { put(v, 8); }
    void str(std::string_view s) {
        for (char c : s)
            bytes.push_back(static_cast<std::byte>(c));
    }
    void zeros(std::size_t n) { bytes.insert(bytes.end(), n, std::byte{0}); }
    void align(std::size_t a) {
        while (bytes.size() % a != 0)
            bytes.push_back(std::byte{0});
    }
    void append(std::span<const std::byte> b) { bytes.insert(bytes.end(), b.begin(), b.end()); }

    void set_u16(std::size_t at, std::uint64_t v) { set(at, v, 2); }
    void set_u32(std::size_t at, std::uint64_t v) { set(at, v, 4); }
    void set_u64(std::size_t at, std::uint64_t v) { set(at, v, 8); }
    void set_u8(std::size_t at, std::uint64_t v) { set(at, v, 1); }

private:
    void put(std::uint64_t v, int n) {
        for (int i = 0; i < n; ++i)
            bytes.push_back(static_cast<std::byte>((v >> (8 * i)) & 0xff));
    }
    void set(std::size_t at, std::uint64_t v, int n) {
        for (int i = 0; i < n; ++i) {
            bytes.at(at + static_cast<std::size_t>(i)) =
                static_cast<std::byte>((v >> (8 * i)) & 0xff);
        }
    }
};

// An ELF header for a 64-bit uFork file of the given type, with `phnum`
// program headers right after it.
inline ByteBuffer elf_header(std::uint16_t type, std::uint64_t entry, std::uint16_t phnum) {
    ByteBuffer b;
    b.u8(0x7f);
    b.str("ELF");
    b.u8(2);  // ELFCLASS64
    b.u8(1);  // ELFDATA2LSB
    b.u8(1);  // EV_CURRENT
    b.u8(0);  // ELFOSABI_NONE
    b.zeros(8);
    b.u16(type);
    b.u16(0x5546);
    b.u32(1);
    b.u64(entry);
    b.u64(phnum ? 64 : 0);  // e_phoff
    b.u64(0);               // e_shoff
    b.u32(0);               // e_flags
    b.u16(64);
    b.u16(56);
    b.u16(phnum);
    b.u16(64);
    b.u16(0);
    b.u16(0);
    return b;
}

inline void program_header(ByteBuffer& b, std::uint32_t type, std::uint32_t flags,
                           std::uint64_t offset, std::uint64_t vaddr, std::uint64_t size,
                           std::uint64_t align) {
    b.u32(type);
    b.u32(flags);
    b.u64(offset);
    b.u64(vaddr);
    b.u64(vaddr);
    b.u64(size);
    b.u64(size);
    b.u64(align);
}

}  // namespace test

namespace test {

// One note, with the name and the descriptor padded to 4 bytes.
inline void note(ByteBuffer& b, std::string_view owner, std::uint32_t type,
                 std::span<const std::byte> desc) {
    b.u32(owner.size() + 1);
    b.u32(desc.size());
    b.u32(type);
    b.str(owner);
    b.u8(0);
    b.align(4);
    b.append(desc);
    b.align(4);
}

inline std::vector<std::byte> target_desc(std::uint8_t machine, std::uint8_t profile,
                                          std::uint32_t capacity) {
    ByteBuffer d;
    d.u8(machine);
    d.u8(profile);
    d.u16(0);
    d.u32(capacity);
    return d.bytes;
}

inline std::vector<std::byte> devices_desc(std::initializer_list<std::int32_t> keys) {
    ByteBuffer d;
    for (auto k : keys)
        d.u32(static_cast<std::uint32_t>(k));
    return d.bytes;
}

}  // namespace test
