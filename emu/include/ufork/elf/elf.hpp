// The ELF structures and values of the Furca object format (base §3, addendum
// A §3) for 64-bit files, and the reader of their headers.
#pragma once

#include <cstdint>
#include <expected>
#include <vector>

#include "ufork/elf/byte_reader.hpp"
#include "ufork/load_error.hpp"

namespace ufork::elf {

// e_ident and the header
inline constexpr std::uint8_t ELFCLASS32 = 1;
inline constexpr std::uint8_t ELFCLASS64 = 2;
inline constexpr std::uint8_t ELFDATA2LSB = 1;
inline constexpr std::uint8_t ELFDATA2MSB = 2;
inline constexpr std::uint8_t EV_CURRENT = 1;
inline constexpr std::uint8_t ELFOSABI_NONE = 0;
inline constexpr std::uint16_t ET_REL = 1;
inline constexpr std::uint16_t ET_EXEC = 2;
inline constexpr std::uint16_t ET_DYN = 3;
inline constexpr std::uint16_t EM_UFORK = 0x5546;
inline constexpr std::uint32_t EF_UFORK_WORD16 = 1;
inline constexpr std::uint16_t EHDR_SIZE = 64;
inline constexpr std::uint16_t PHDR_SIZE = 56;
inline constexpr std::uint16_t SHDR_SIZE = 64;

// Program headers
inline constexpr std::uint32_t PT_NULL = 0;
inline constexpr std::uint32_t PT_LOAD = 1;
inline constexpr std::uint32_t PT_DYNAMIC = 2;
inline constexpr std::uint32_t PT_NOTE = 4;
inline constexpr std::uint32_t PF_X = 1;
inline constexpr std::uint32_t PF_W = 2;
inline constexpr std::uint32_t PF_R = 4;

// Sections
inline constexpr std::uint32_t SHT_NULL = 0;
inline constexpr std::uint32_t SHT_PROGBITS = 1;
inline constexpr std::uint32_t SHT_SYMTAB = 2;
inline constexpr std::uint32_t SHT_STRTAB = 3;
inline constexpr std::uint32_t SHT_RELA = 4;
inline constexpr std::uint32_t SHT_HASH = 5;
inline constexpr std::uint32_t SHT_DYNAMIC = 6;
inline constexpr std::uint32_t SHT_NOTE = 7;
inline constexpr std::uint32_t SHT_DYNSYM = 11;
inline constexpr std::uint32_t SHT_RELR = 19;
inline constexpr std::uint32_t SHT_UFORK_MODULES = 0x70000003;
inline constexpr std::uint32_t SHT_UFORK_NEEDED = 0x70000004;
inline constexpr std::uint16_t SHN_UNDEF = 0;
inline constexpr std::uint16_t SHN_ABS = 0xfff1;
inline constexpr std::uint16_t SHN_UFORK_TAGS = 0xff00;

// Symbols
inline constexpr std::uint8_t STB_LOCAL = 0;
inline constexpr std::uint8_t STB_GLOBAL = 1;
inline constexpr std::uint8_t STB_WEAK = 2;
inline constexpr std::uint8_t STT_NOTYPE = 0;
inline constexpr std::uint8_t STT_OBJECT = 1;
inline constexpr std::uint8_t STT_FUNC = 2;
inline constexpr std::uint8_t STT_SECTION = 3;
inline constexpr std::uint8_t STT_FILE = 4;
inline constexpr std::uint8_t STT_UFORK_TAGS = 13;
inline constexpr std::uint8_t STT_UFORK_ATOM = 14;
inline constexpr std::uint16_t SYM_SIZE = 24;

// Relocations
inline constexpr std::uint32_t R_UFORK_NONE = 0;
inline constexpr std::uint32_t R_UFORK_VALUE32 = 1;
inline constexpr std::uint32_t R_UFORK_TAG32 = 2;
inline constexpr std::uint32_t R_UFORK_VALUE64 = 6;
inline constexpr std::uint32_t R_UFORK_TAG64 = 7;
inline constexpr std::uint32_t R_UFORK_ABS64 = 8;
inline constexpr std::uint32_t R_UFORK_RELATIVE32 = 9;
inline constexpr std::uint32_t R_UFORK_RELATIVE64 = 10;
inline constexpr std::uint16_t RELA_SIZE = 24;

// Notes
inline constexpr std::uint32_t NT_GNU_BUILD_ID = 3;
inline constexpr std::uint32_t NT_FURCA_MODULE = 1;
inline constexpr std::uint32_t NT_FURCA_TARGET = 2;
inline constexpr std::uint32_t NT_FURCA_DEVICES = 3;

// Dynamic tags
inline constexpr std::int64_t DT_NULL = 0;
inline constexpr std::int64_t DT_NEEDED = 1;
inline constexpr std::int64_t DT_HASH = 4;
inline constexpr std::int64_t DT_STRTAB = 5;
inline constexpr std::int64_t DT_SYMTAB = 6;
inline constexpr std::int64_t DT_RELA = 7;
inline constexpr std::int64_t DT_RELASZ = 8;
inline constexpr std::int64_t DT_RELAENT = 9;
inline constexpr std::int64_t DT_STRSZ = 10;
inline constexpr std::int64_t DT_SYMENT = 11;
inline constexpr std::int64_t DT_SONAME = 14;
inline constexpr std::int64_t DT_FLAGS = 30;
inline constexpr std::int64_t DT_RELRSZ = 35;
inline constexpr std::int64_t DT_RELR = 36;
inline constexpr std::int64_t DT_RELRENT = 37;
inline constexpr std::int64_t DT_FLAGS_1 = 0x6ffffffb;
inline constexpr std::int64_t DT_UFORK_MODULES = 0x70000001;
inline constexpr std::int64_t DT_UFORK_MODULESSZ = 0x70000002;
inline constexpr std::int64_t DT_UFORK_NEEDED = 0x70000003;
inline constexpr std::int64_t DT_UFORK_NEEDEDSZ = 0x70000004;
inline constexpr std::uint64_t DF_TEXTREL = 0x4;
inline constexpr std::uint64_t DF_BIND_NOW = 0x8;
inline constexpr std::uint64_t DF_1_NOW = 0x1;
inline constexpr std::uint64_t DF_1_PIE = 0x08000000;
inline constexpr std::uint16_t DYN_SIZE = 16;

// The size in bytes of a word and of a quad in 64-bit files (base §3.2).
inline constexpr std::uint64_t WORD_SIZE = 8;
inline constexpr std::uint64_t QUAD_SIZE = 32;

struct Header {
    std::uint16_t type;  // ET_EXEC or ET_DYN
    std::uint64_t entry;
    std::uint64_t phoff;
    std::uint64_t shoff;
    std::uint16_t phnum;
    std::uint16_t shnum;
    std::uint16_t shstrndx;
};

struct ProgramHeader {
    std::uint32_t type;
    std::uint32_t flags;
    std::uint64_t offset;
    std::uint64_t vaddr;
    std::uint64_t filesz;
    std::uint64_t memsz;
    std::uint64_t align;
};

// Reads and checks the ELF header: ELFCLASS64, ELFDATA2LSB, EV_CURRENT,
// ELFOSABI_NONE, EM_UFORK, e_flags 0, and ET_EXEC or ET_DYN.
[[nodiscard]] std::expected<Header, LoadError> read_header(const ByteReader& file);

// Reads the program header table that `header` describes.
[[nodiscard]] std::expected<std::vector<ProgramHeader>, LoadError> read_program_headers(
    const ByteReader& file, const Header& header);

}  // namespace ufork::elf
