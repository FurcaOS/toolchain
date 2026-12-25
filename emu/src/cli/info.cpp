#include "ufork/cli/info.hpp"

#include <array>
#include <cstdarg>
#include <cstdio>
#include <ostream>
#include <string>

#include "ufork/elf/byte_reader.hpp"
#include "ufork/elf/dynamic.hpp"
#include "ufork/elf/elf.hpp"
#include "ufork/elf/notes.hpp"
#include "ufork/elf/symbols.hpp"

namespace ufork::cli {

namespace {

using namespace ufork::elf;

[[gnu::format(printf, 1, 2)]] std::string fmt(const char* format, ...) {
    std::array<char, 256> buf{};
    va_list args;
    va_start(args, format);
    std::vsnprintf(buf.data(), buf.size(), format, args);
    va_end(args);
    return buf.data();
}

unsigned long long ull(std::uint64_t v) {
    return static_cast<unsigned long long>(v);
}

std::string type_name(std::uint16_t type) {
    switch (type) {
        case ET_EXEC:
            return "ET_EXEC (static image)";
        case ET_DYN:
            return "ET_DYN (shared object)";
        default:
            return fmt("%u", type);
    }
}

std::string segment_name(std::uint32_t type) {
    switch (type) {
        case PT_NULL:
            return "PT_NULL";
        case PT_LOAD:
            return "PT_LOAD";
        case PT_DYNAMIC:
            return "PT_DYNAMIC";
        case PT_NOTE:
            return "PT_NOTE";
        default:
            return fmt("0x%x", type);
    }
}

std::string flags_name(std::uint32_t flags) {
    std::string s;
    s += (flags & PF_R) != 0 ? 'R' : '-';
    s += (flags & PF_W) != 0 ? 'W' : '-';
    s += (flags & PF_X) != 0 ? 'X' : '-';
    return s;
}

std::string machine_name(std::uint8_t machine) {
    constexpr std::array<const char*, 4> names{"Js", "Rust", "Fpga", "Os"};
    return machine < names.size() ? names[machine] : fmt("%u", machine);
}

std::string symbol_type(std::uint8_t type) {
    switch (type) {
        case STT_NOTYPE:
            return "NOTYPE";
        case STT_OBJECT:
            return "OBJECT";
        case STT_FUNC:
            return "FUNC";
        case STT_SECTION:
            return "SECTION";
        case STT_FILE:
            return "FILE";
        case STT_UFORK_TAGS:
            return "TAGS";
        case STT_UFORK_ATOM:
            return "ATOM";
        default:
            return fmt("%u", type);
    }
}

std::string symbol_bind(std::uint8_t bind) {
    switch (bind) {
        case STB_LOCAL:
            return "LOCAL";
        case STB_GLOBAL:
            return "GLOBAL";
        case STB_WEAK:
            return "WEAK";
        default:
            return fmt("%u", bind);
    }
}

void print_notes(const Notes& notes, std::ostream& out) {
    if (notes.build_id) {
        std::string hex;
        for (const std::byte b : *notes.build_id)
            hex += fmt("%02x", static_cast<unsigned>(b));
        out << "  build id  " << hex << '\n';
    }
    if (notes.target) {
        const auto& t = *notes.target;
        out << "  target    machine " << machine_name(t.machine) << ", profile "
            << (t.profile == 0   ? "debug"
                : t.profile == 1 ? "release"
                                 : fmt("%u", t.profile))
            << ", ROM capacity "
            << (t.rom_capacity == 0xFFFF'FFFF ? std::string("any")
                                              : fmt("%u quads", t.rom_capacity))
            << '\n';
    }
    if (notes.devices) {
        out << "  devices  ";
        if (notes.devices->empty()) out << " none";
        for (const std::int32_t d : *notes.devices)
            out << ' ' << d;
        out << '\n';
    }
}

std::string where(const Symbol& s) {
    switch (s.shndx) {
        case SHN_ABS:
            return "ABS";
        case SHN_UNDEF:
            return "UND";
        case SHN_UFORK_TAGS:
            return "TAGS";
        default:
            return fmt("^%04llx", ull(s.value / QUAD_SIZE));
    }
}

void print_symbol(const Symbol& s, std::ostream& out) {
    out << fmt("  %-6s 0x%06llx size 0x%04llx %-7s %-6s %s\n", where(s).c_str(), ull(s.value),
               ull(s.size), symbol_type(s.type).c_str(), symbol_bind(s.bind).c_str(),
               s.name.c_str());
}

std::string hash_hex(const Hash& h) {
    std::string s;
    for (const std::byte b : h)
        s += fmt("%02x", static_cast<unsigned>(b));
    return s;
}

// The dynamic section, the Furca tables and .dynsym (addendum A §5 to §8).
std::expected<void, LoadError> print_dynamic(const ByteReader& file,
                                             const std::vector<ProgramHeader>& segments,
                                             std::ostream& out) {
    auto d = read_dynamic(file, segments);
    if (!d) return std::unexpected(d.error());
    if (auto t = read_dynamic_tables(file, *d); !t) return std::unexpected(t.error());
    out << "Dynamic\n";
    std::size_t needed = 0;
    for (const auto& [tag, value] : d->entries) {
        std::string shown = fmt("0x%llx", ull(value));
        if (tag == DT_NEEDED && needed < d->needed.size()) shown = d->needed[needed++];
        if (tag == DT_SONAME) shown = d->soname.value_or(shown);
        out << fmt("  %-20s %s\n", std::string(dynamic_tag_name(tag)).c_str(), shown.c_str());
    }
    out << "  kind                 " << (d->is_program() ? "program (DF_1_PIE)" : "library")
        << '\n';
    out << "Modules\n";
    if (d->module_entries.empty()) out << "  none\n";
    for (const auto& m : d->module_entries) {
        out << "  " << m.name << "  interface " << hash_hex(m.interface)
            << (m.exported ? "  exported" : "  private") << '\n';
    }
    out << "Needed modules\n";
    if (d->needed_entries.empty()) out << "  none\n";
    for (const auto& n : d->needed_entries) {
        const std::string lib =
            n.library < d->needed.size() ? d->needed[n.library] : fmt("#%llu", ull(n.library));
        out << "  " << n.name << "  from " << lib << "  interface " << hash_hex(n.interface)
            << '\n';
    }
    out << "Dynamic symbols\n";
    if (d->symbols.empty()) out << "  none\n";
    for (const Symbol& s : d->symbols)
        print_symbol(s, out);
    return {};
}

}  // namespace

std::expected<void, LoadError> print_info(std::span<const std::byte> bytes, std::ostream& out) {
    const ByteReader file{bytes};
    const auto header = read_header(file);
    if (!header) return std::unexpected(header.error());
    const auto segments = read_program_headers(file, *header);
    if (!segments) return std::unexpected(segments.error());
    const auto symbols = read_static_symbols(file, *header);
    if (!symbols) return std::unexpected(symbols.error());

    out << "ELF header\n"
        << "  type      " << type_name(header->type) << '\n'
        << "  entry     " << fmt("0x%llx", ull(header->entry)) << '\n'
        << "  segments  " << header->phnum << fmt(" at 0x%llx", ull(header->phoff)) << '\n'
        << "  sections  " << header->shnum << fmt(" at 0x%llx", ull(header->shoff)) << '\n';

    out << "Segments\n";
    for (const ProgramHeader& p : *segments) {
        out << fmt("  %-10s offset 0x%06llx vaddr 0x%06llx filesz 0x%06llx memsz 0x%06llx %s",
                   segment_name(p.type).c_str(), ull(p.offset), ull(p.vaddr), ull(p.filesz),
                   ull(p.memsz), flags_name(p.flags).c_str());
        if (p.type == PT_LOAD) out << fmt(" (%llu quads)", ull(p.memsz / QUAD_SIZE));
        out << '\n';
    }

    out << "Notes\n";
    for (const ProgramHeader& p : *segments) {
        if (p.type != PT_NOTE) continue;
        const auto notes = read_notes(file, p);
        if (!notes) return std::unexpected(notes.error());
        print_notes(*notes, out);
    }

    if (header->type == ET_DYN) {
        if (auto r = print_dynamic(file, *segments, out); !r) return r;
    }

    out << "Symbols\n";
    if (symbols->empty()) out << "  none (stripped)\n";
    for (const Symbol& s : symbols->symbols())
        print_symbol(s, out);
    return {};
}

}  // namespace ufork::cli
