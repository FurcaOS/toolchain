#include "ufork/loader/loader.hpp"

#include <string>

#include "ufork/elf/byte_reader.hpp"

namespace ufork {

namespace {

std::unexpected<LoadError> fail(LoadErrorKind kind, std::string message,
                                std::optional<std::uint64_t> offset = std::nullopt) {
    return std::unexpected(LoadError{kind, std::move(message), offset});
}

std::string hex(std::uint64_t v) {
    char buf[24];
    std::snprintf(buf, sizeof buf, "0x%llx", static_cast<unsigned long long>(v));
    return buf;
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
    if (!notes->target) return fail(LoadErrorKind::note, "no NT_FURCA_TARGET note");
    const auto& target = *notes->target;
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
        if (m.device(key) == nullptr) {
            return fail(LoadErrorKind::target, "the image needs device " + std::to_string(key) +
                                                   ", which is not installed");
        }
    }
    return out;
}

}  // namespace ufork
