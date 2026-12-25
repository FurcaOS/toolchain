#include "ufork/loader/loader.hpp"

#include <algorithm>
#include <array>
#include <cstdio>
#include <string>

#include "ufork/elf/byte_reader.hpp"

namespace ufork {

namespace {

std::unexpected<LoadError> fail(LoadErrorKind kind, std::string message,
                                std::optional<std::uint64_t> offset = std::nullopt) {
    return std::unexpected(LoadError{kind, std::move(message), offset});
}

std::string hex(std::uint64_t v) {
    std::array<char, 24> buf{};
    std::snprintf(buf.data(), buf.size(), "0x%llx", static_cast<unsigned long long>(v));
    return buf.data();
}

}  // namespace

std::expected<ImageLayout, LoadError> check_image(const Machine& m,
                                                  std::span<const std::byte> file) {
    const elf::ByteReader reader{file};
    // 1. The header.
    const auto header = elf::read_header(reader);
    if (!header) return std::unexpected(header.error());
    if (header->type != elf::ET_EXEC) {
        return fail(LoadErrorKind::header,
                    "a static image must be ET_EXEC; e_type is " + std::to_string(header->type));
    }
    if (header->entry != IMAGE_ENTRY) {
        return fail(LoadErrorKind::header,
                    "e_entry is " + hex(header->entry) + ", expected 0x200 (quad 16 of 32 bytes)");
    }
    // 2. The segments.
    const auto phdrs = elf::read_program_headers(reader, *header);
    if (!phdrs) return std::unexpected(phdrs.error());
    ImageLayout out{.header = *header, .load = {}, .notes = {}, .quads = 0};
    const elf::ProgramHeader* load = nullptr;
    const elf::ProgramHeader* note = nullptr;
    for (std::size_t i = 0; i < phdrs->size(); ++i) {
        const auto& ph = (*phdrs)[i];
        const std::uint64_t at = header->phoff + i * 56;
        if (ph.type == elf::PT_LOAD) {
            if (load != nullptr) {
                return fail(LoadErrorKind::segment,
                            "segment " + std::to_string(i) + " is a second PT_LOAD segment", at);
            }
            load = &ph;
        } else if (ph.type == elf::PT_NOTE) {
            if (note != nullptr) {
                return fail(LoadErrorKind::segment,
                            "segment " + std::to_string(i) + " is a second PT_NOTE segment", at);
            }
            note = &ph;
        }
    }
    if (load == nullptr) return fail(LoadErrorKind::segment, "no PT_LOAD segment");
    if (note == nullptr) return fail(LoadErrorKind::segment, "no PT_NOTE segment");
    if ((load->flags & elf::PF_X) == 0) {
        return fail(LoadErrorKind::segment, "the PT_LOAD segment is not executable (PF_X)");
    }
    if (load->vaddr != 0) {
        return fail(LoadErrorKind::segment,
                    "the PT_LOAD segment is at " + hex(load->vaddr) + ", expected 0");
    }
    if (load->filesz != load->memsz) {
        return fail(LoadErrorKind::segment, "the PT_LOAD segment has p_filesz " +
                                                hex(load->filesz) + " but p_memsz " +
                                                hex(load->memsz));
    }
    if (load->filesz % 32 != 0) {
        return fail(LoadErrorKind::segment, "the PT_LOAD segment has " + hex(load->filesz) +
                                                " bytes, not a multiple of 32 (a partial quad)");
    }
    out.load = *load;
    out.quads = load->filesz / 32;
    // 3. The notes.
    const auto notes = elf::read_notes(reader, *note);
    if (!notes) return std::unexpected(notes.error());
    out.notes = *notes;
    const auto& found = notes->target;
    if (!found) return fail(LoadErrorKind::note, "no NT_FURCA_TARGET note");
    const auto& target = *found;
    if (target.machine != elf::MACHINE_OS) {
        return fail(LoadErrorKind::target, "the target note names the machine " +
                                               std::to_string(target.machine) +
                                               ", expected 3 (Os)");
    }
    const Raw rom_max = m.config().rom_max;
    if (target.rom_capacity != ROM_CAPACITY_ANY && rom_max < target.rom_capacity) {
        return fail(LoadErrorKind::target,
                    "the image was linked for a ROM of " + std::to_string(target.rom_capacity) +
                        " quads; the configured ROM has " + std::to_string(rom_max));
    }
    if (out.quads > rom_max) {
        return fail(LoadErrorKind::rom, "the segment has " + std::to_string(out.quads) +
                                            " quads; the configured ROM has " +
                                            std::to_string(rom_max));
    }
    for (const std::int32_t key : notes->devices.value_or(std::vector<std::int32_t>{})) {
        if (!m.has_device(key)) {
            return fail(LoadErrorKind::target, "the image needs device " + std::to_string(key) +
                                                   ", which is not installed");
        }
    }
    return out;
}

}  // namespace ufork

namespace ufork {

namespace {

constexpr std::array<char, 4> FIELD_NAMES{'T', 'X', 'Y', 'Z'};

std::string quad_field(Raw q, std::size_t f) {
    return "quad " + std::to_string(q) + " field " + FIELD_NAMES[f];
}

}  // namespace

std::expected<std::vector<Quad>, LoadError> read_image_quads(const Machine& m,
                                                             std::span<const std::byte> file,
                                                             const ImageLayout& layout) {
    std::vector<Quad> quads(layout.quads);
    const std::uint64_t base = layout.load.offset;
    for (Raw q = 0; q < layout.quads; ++q) {
        for (std::size_t f = 0; f < 4; ++f) {
            const std::uint64_t at = base + q * 32 + f * 8;
            const Word w =
                Word::from_raw(elf::ByteReader::load_le<std::uint64_t>(file.subspan(at, 8)));
            if (!w.is_fix() && !(w.is_rom() && w.ofs() < layout.quads)) {
                const std::string why = w.is_rom()   ? "points past the segment"
                                        : w.is_ram() ? "is a RAM pointer"
                                        : w.is_cap() ? "is a capability"
                                                     : "is not a word a file may hold";
                return fail(LoadErrorKind::word, quad_field(q, f) + " " + why, at);
            }
            quads[q][f] = w;
        }
    }
    const auto reserved = m.rom();
    for (Raw q = 0; q < ROM_BASE_OFS && q < layout.quads; ++q) {
        if (quads[q] != reserved[q]) {
            return fail(LoadErrorKind::word,
                        "quad " + std::to_string(q) + " differs from the reserved ROM quad",
                        base + q * 32);
        }
    }
    if (layout.quads <= ROM_BASE_OFS || quads[ROM_BASE_OFS][T] != INSTR_T) {
        return fail(LoadErrorKind::word, "quad 16, the entry, is not an instruction",
                    base + ROM_BASE_OFS * 32);
    }
    return quads;
}

std::expected<void, LoadError> Loader::load_image(std::span<const std::byte> file,
                                                  std::string name) {
    if (!map_.empty() || m_.rom_size() > ROM_BASE_OFS) {
        return fail(LoadErrorKind::rom, "the machine already holds an image");
    }
    const auto layout = check_image(m_, file);
    if (!layout) return std::unexpected(layout.error());
    const auto quads = read_image_quads(m_, file, *layout);
    if (!quads) return std::unexpected(quads.error());
    const auto symbols = elf::read_static_symbols(elf::ByteReader{file}, layout->header);
    if (!symbols) return std::unexpected(symbols.error());
    // 5. Copy, after every check, so that a failed load changes nothing.
    const std::span<const Quad> user{quads->begin() + ROM_BASE_OFS, quads->end()};
    if (m_.rom_write(ROM_BASE_OFS, user) != E_OK) {
        return fail(LoadErrorKind::rom, "ROM is full");
    }
    map_.push_back(LoadedFile{.name = std::move(name),
                              .build_id = layout->notes.build_id,
                              .base = 0,
                              .quads = layout->quads,
                              .symbols = *symbols,
                              .is_static = true});
    sync_ranges();
    return boot(Word::rom(ROM_BASE_OFS), grants_for(layout->notes.devices));
}

std::vector<std::int64_t> Loader::grants_for(
    const std::optional<std::vector<std::int32_t>>& listed) const {
    std::vector<std::int64_t> grants;
    if (options_.grant_all) {
        grants = m_.device_keys();
    } else {
        for (const std::int32_t key : listed.value_or(std::vector<std::int32_t>{})) {
            if (std::find(grants.begin(), grants.end(), key) == grants.end()) grants.push_back(key);
        }
    }
    return grants;
}

// boot.md: the bootstrap actor [#actor_t, beh, #nil, #?], the boot message
// (a dictionary from device key to capability), and the bootstrap event under
// the root sponsor.
std::expected<void, LoadError> Loader::boot(Word beh, const std::vector<std::int64_t>& grants) {
    const auto full = [] { return fail(LoadErrorKind::rom, "RAM is full while booting"); };
    Word dict = NIL;
    for (auto it = grants.rbegin(); it != grants.rend(); ++it) {
        // A static device's own capability, or a proxy of the host device.
        const auto cap = m_.grant_device(*it);
        if (!cap) return full();
        const auto d = m_.reserve(Quad{DICT_T, fix(*it), *cap, dict});
        if (!d) return full();
        dict = *d;
    }
    const auto actor = m_.reserve(Quad{ACTOR_T, beh, NIL, UNDEF});
    if (!actor) return full();
    const auto ep = m_.reserve(Quad{SPONSOR, Machine::ptr_to_cap(*actor), dict, NIL});
    if (!ep) return full();
    m_.event_enqueue(*ep);
    return {};
}

void Loader::sync_ranges() {
    std::vector<RomRange> ranges;
    ranges.reserve(map_.size());
    for (std::size_t i = 0; i < map_.size(); ++i)
        ranges.push_back(RomRange{.base = map_[i].base, .quads = map_[i].quads, .id = i});
    std::sort(ranges.begin(), ranges.end(),
              [](const RomRange& a, const RomRange& b) { return a.base < b.base; });
    m_.set_rom_ranges(std::move(ranges));
}

bool Loader::marked(std::size_t i) const noexcept {
    const auto& ranges = m_.rom_ranges();
    for (std::size_t r = 0; r < ranges.size(); ++r) {
        if (ranges[r].id == i) return m_.rom_marks()[r] != 0;
    }
    return false;
}

const LoadedFile* Loader::file_at(Word w) const noexcept {
    if (!w.is_rom()) return nullptr;
    for (const auto& f : map_) {
        if (w.ofs() >= f.base && w.ofs() < f.base + f.quads) return &f;
    }
    return nullptr;
}

}  // namespace ufork
