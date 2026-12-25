// The build id of the running program, read from its memory: the file on disk
// may have been replaced since it was started.
#include <cstdint>
#include <cstring>

#include "ufork/jit/cache.hpp"

#ifdef __APPLE__
#include <dlfcn.h>
#include <mach-o/loader.h>
#else
#include <elf.h>
#include <link.h>
#endif

namespace ufork::jit {

namespace {

// An object of this file, to find the program or library that holds it.
constinit const int HERE = 0;

template <typename T>
T read(const std::byte* p) noexcept {
    T v{};
    std::memcpy(&v, p, sizeof(T));
    return v;
}

#ifndef __APPLE__

struct Search {
    std::uintptr_t address;
    std::vector<std::byte> id;
};

constexpr std::size_t align_up(std::size_t n, std::size_t to) noexcept {
    return (n + to - 1) / to * to;
}

// NT_GNU_BUILD_ID in a segment of notes.
void find_note(std::span<const std::byte> notes, std::size_t align, std::vector<std::byte>& id) {
    std::size_t at = 0;
    while (notes.size() - at >= sizeof(ElfW(Nhdr))) {
        const auto note = read<ElfW(Nhdr)>(&notes[at]);
        const std::size_t name = at + sizeof(ElfW(Nhdr));
        const std::size_t desc = align_up(name + note.n_namesz, align);
        const std::size_t end = desc + note.n_descsz;
        if (end > notes.size()) return;
        if (note.n_type == NT_GNU_BUILD_ID && note.n_namesz == 4 &&
            std::memcmp(&notes[name], "GNU", 4) == 0) {
            const auto found = notes.subspan(desc, note.n_descsz);
            id.assign(found.begin(), found.end());
            return;
        }
        at = align_up(end, align);
        if (at > notes.size()) return;
    }
}

int visit(dl_phdr_info* info, std::size_t /*size*/, void* data) {
    auto& search = *static_cast<Search*>(data);
    const std::span headers{info->dlpi_phdr, info->dlpi_phnum};
    bool here = false;
    for (const auto& h : headers) {
        const std::uintptr_t start = info->dlpi_addr + h.p_vaddr;
        here = here || (h.p_type == PT_LOAD && search.address >= start &&
                        search.address - start < h.p_memsz);
    }
    if (!here) return 0;
    for (const auto& h : headers) {
        if (h.p_type != PT_NOTE || !search.id.empty()) continue;
        // NOLINTNEXTLINE(*-reinterpret-cast, performance-no-int-to-ptr)
        const auto* notes = reinterpret_cast<const std::byte*>(info->dlpi_addr + h.p_vaddr);
        find_note({notes, h.p_memsz}, h.p_align == 8 ? 8 : 4, search.id);
    }
    return 1;
}

#endif

}  // namespace

std::vector<std::byte> build_id() {
#ifdef __APPLE__
    Dl_info info{};
    if (::dladdr(&HERE, &info) == 0) return {};
    const auto* base = static_cast<const std::byte*>(info.dli_fbase);
    const auto header = read<mach_header_64>(base);
    if (header.magic != MH_MAGIC_64) return {};
    const std::byte* at = base + sizeof(mach_header_64);
    for (std::uint32_t i = 0; i < header.ncmds; ++i) {
        const auto command = read<load_command>(at);
        if (command.cmd == LC_UUID) {
            const auto uuid = read<uuid_command>(at);
            std::vector<std::byte> id(sizeof(uuid.uuid));
            std::memcpy(id.data(), &uuid.uuid, id.size());
            return id;
        }
        at += command.cmdsize;
    }
    return {};
#else
    // NOLINTNEXTLINE(*-reinterpret-cast)
    Search search{.address = reinterpret_cast<std::uintptr_t>(&HERE), .id = {}};
    ::dl_iterate_phdr(visit, &search);
    return search.id;
#endif
}

}  // namespace ufork::jit
