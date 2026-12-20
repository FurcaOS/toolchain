#include "ufork/elf/notes.hpp"

#include <string>
#include <string_view>

namespace ufork::elf {

namespace {

std::unexpected<LoadError> note_error(std::string message, std::uint64_t offset) {
    return std::unexpected(LoadError{LoadErrorKind::note, std::move(message), offset});
}

std::uint64_t pad(std::uint64_t n, std::uint64_t a) {
    return (n + a - 1) / a * a;
}

std::string_view as_text(Bytes b) {
    // The name without its terminating NUL.
    std::size_t n = b.size();
    while (n > 0 && b[n - 1] == std::byte{0})
        --n;
    return {reinterpret_cast<const char*>(b.data()), n};  // NOLINT: bytes viewed as text
}

}  // namespace

std::expected<Notes, LoadError> read_notes(const ByteReader& file, const ProgramHeader& segment) {
    auto data = file.range(segment.offset, segment.filesz, "the PT_NOTE segment");
    if (!data) return std::unexpected(data.error());
    // gABI notes of 64-bit files may be aligned to 8; GNU tools and the
    // Furca toolchain align them to 4.
    const std::uint64_t align = segment.align == 8 ? 8 : 4;
    const ByteReader r{*data};
    Notes notes;
    std::uint64_t o = 0;
    while (o < r.size()) {
        const std::uint64_t at = segment.offset + o;
        auto namesz = r.u32(o, "a note header");
        auto descsz = r.u32(o + 4, "a note header");
        auto type = r.u32(o + 8, "a note header");
        if (!namesz || !descsz || !type) {
            return note_error("a note header extends past the end of the PT_NOTE segment", at);
        }
        const std::uint64_t name_at = o + 12;
        const std::uint64_t desc_at = name_at + pad(*namesz, align);
        auto name = r.range(name_at, *namesz, "a note name");
        auto desc = r.range(desc_at, *descsz, "a note descriptor");
        if (!name || !desc) {
            return note_error("a note extends past the end of the PT_NOTE segment", at);
        }
        const std::string_view owner = as_text(*name);
        if (owner == "GNU" && *type == NT_GNU_BUILD_ID) {
            notes.build_id.emplace(desc->begin(), desc->end());
        } else if (owner == "Furca" && *type == NT_FURCA_TARGET) {
            if (desc->size() != 8) {
                return note_error("the target note NT_FURCA_TARGET has a descriptor of " +
                                      std::to_string(desc->size()) + " bytes, expected 8",
                                  at);
            }
            notes.target = TargetNote{
                .machine = std::to_integer<std::uint8_t>((*desc)[0]),
                .profile = std::to_integer<std::uint8_t>((*desc)[1]),
                .rom_capacity = ByteReader::load_le<std::uint32_t>(desc->subspan(4)),
            };
        } else if (owner == "Furca" && *type == NT_FURCA_DEVICES) {
            if (desc->size() % 4 != 0) {
                return note_error("the devices note NT_FURCA_DEVICES has a descriptor of " +
                                      std::to_string(desc->size()) + " bytes, not a multiple of 4",
                                  at);
            }
            std::vector<std::int32_t> keys;
            for (std::size_t i = 0; i < desc->size(); i += 4) {
                keys.push_back(static_cast<std::int32_t>(
                    ByteReader::load_le<std::uint32_t>(desc->subspan(i))));
            }
            notes.devices = std::move(keys);
        }
        o = desc_at + pad(*descsz, align);
    }
    return notes;
}

}  // namespace ufork::elf
