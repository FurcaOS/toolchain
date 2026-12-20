#include <array>
#include <cstdio>
#include <string>

#include "ufork/elf/elf.hpp"

namespace ufork::elf {

namespace {

std::unexpected<LoadError> header_error(std::string message, std::uint64_t offset) {
    return std::unexpected(LoadError{LoadErrorKind::header, std::move(message), offset});
}

std::string hex(std::uint64_t v) {
    std::array<char, 24> buf{};
    std::snprintf(buf.data(), buf.size(), "0x%llx", static_cast<unsigned long long>(v));
    return buf.data();
}

}  // namespace

std::expected<Header, LoadError> read_header(const ByteReader& file) {
    auto ident = file.range(0, 16, "the ELF identification");
    if (!ident) return std::unexpected(ident.error());
    const auto id = [&](std::size_t i) { return std::to_integer<std::uint8_t>((*ident)[i]); };
    if (id(0) != 0x7f || id(1) != 'E' || id(2) != 'L' || id(3) != 'F') {
        return header_error("not an ELF file", 0);
    }
    if (id(4) == ELFCLASS32) {
        return header_error("ELFCLASS32: only 64-bit words are supported", 4);
    }
    if (id(4) != ELFCLASS64)
        return header_error("EI_CLASS is " + hex(id(4)) + ", expected ELFCLASS64", 4);
    if (id(5) != ELFDATA2LSB) {
        return header_error("EI_DATA is " + hex(id(5)) + ", expected ELFDATA2LSB", 5);
    }
    if (id(6) != EV_CURRENT) return header_error("EI_VERSION is " + hex(id(6)) + ", expected 1", 6);
    if (id(7) != ELFOSABI_NONE) {
        return header_error("EI_OSABI is " + hex(id(7)) + ", expected ELFOSABI_NONE", 7);
    }

    auto body = file.range(0, EHDR_SIZE, "the ELF header");
    if (!body) return std::unexpected(body.error());
    const auto u16 = [&](std::size_t o) {
        return ByteReader::load_le<std::uint16_t>(body->subspan(o));
    };
    const auto u32 = [&](std::size_t o) {
        return ByteReader::load_le<std::uint32_t>(body->subspan(o));
    };
    const auto u64 = [&](std::size_t o) {
        return ByteReader::load_le<std::uint64_t>(body->subspan(o));
    };

    Header h{};
    h.type = u16(16);
    const std::uint16_t machine = u16(18);
    const std::uint32_t version = u32(20);
    h.entry = u64(24);
    h.phoff = u64(32);
    h.shoff = u64(40);
    const std::uint32_t flags = u32(48);
    const std::uint16_t ehsize = u16(52);
    const std::uint16_t phentsize = u16(54);
    h.phnum = u16(56);
    const std::uint16_t shentsize = u16(58);
    h.shnum = u16(60);
    h.shstrndx = u16(62);

    if (machine != EM_UFORK) {
        return header_error("e_machine is " + hex(machine) + ", expected " + hex(EM_UFORK), 18);
    }
    if (h.type == ET_REL) {
        return header_error("e_type is ET_REL: objects must be linked first", 16);
    }
    if (h.type != ET_EXEC && h.type != ET_DYN) {
        return header_error("e_type is " + hex(h.type) + ", expected ET_EXEC or ET_DYN", 16);
    }
    if (version != EV_CURRENT)
        return header_error("e_version is " + hex(version) + ", expected 1", 20);
    if (flags != 0) return header_error("e_flags is " + hex(flags) + ", expected 0", 48);
    if (ehsize != EHDR_SIZE)
        return header_error("e_ehsize is " + std::to_string(ehsize) + ", expected 64", 52);
    if (h.phnum != 0 && phentsize != PHDR_SIZE) {
        return header_error("e_phentsize is " + std::to_string(phentsize) + ", expected 56", 54);
    }
    if (h.shnum != 0 && shentsize != SHDR_SIZE) {
        return header_error("e_shentsize is " + std::to_string(shentsize) + ", expected 64", 58);
    }
    if (h.phnum == 0xffff) return header_error("e_phnum PN_XNUM is not supported", 56);
    return h;
}

std::expected<std::vector<ProgramHeader>, LoadError> read_program_headers(const ByteReader& file,
                                                                          const Header& header) {
    auto table = file.range(header.phoff, std::uint64_t{header.phnum} * PHDR_SIZE,
                            "the program header table");
    if (!table) return std::unexpected(table.error());
    std::vector<ProgramHeader> result;
    result.reserve(header.phnum);
    for (std::size_t i = 0; i < header.phnum; ++i) {
        const Bytes p = table->subspan(i * PHDR_SIZE, PHDR_SIZE);
        ProgramHeader ph{};
        ph.type = ByteReader::load_le<std::uint32_t>(p.subspan(0));
        ph.flags = ByteReader::load_le<std::uint32_t>(p.subspan(4));
        ph.offset = ByteReader::load_le<std::uint64_t>(p.subspan(8));
        ph.vaddr = ByteReader::load_le<std::uint64_t>(p.subspan(16));
        ph.filesz = ByteReader::load_le<std::uint64_t>(p.subspan(32));
        ph.memsz = ByteReader::load_le<std::uint64_t>(p.subspan(40));
        ph.align = ByteReader::load_le<std::uint64_t>(p.subspan(48));
        if (ph.type == PT_LOAD || ph.type == PT_NOTE || ph.type == PT_DYNAMIC) {
            const std::uint64_t where = header.phoff + i * PHDR_SIZE;
            if (!in_bounds(ph.offset, ph.filesz, file.size())) {
                return std::unexpected(
                    LoadError{LoadErrorKind::truncated,
                              "program header " + std::to_string(i) + ": its segment (" +
                                  std::to_string(ph.filesz) + " bytes at offset " +
                                  std::to_string(ph.offset) + ") extends past the end of the file",
                              where});
            }
        }
        result.push_back(ph);
    }
    return result;
}

}  // namespace ufork::elf
