#include "ufork/elf/relr.hpp"

namespace ufork::elf {

std::expected<std::vector<std::uint64_t>, LoadError> decode_relr(
    std::span<const std::uint64_t> entries, std::uint64_t file_offset) {
    constexpr std::uint64_t word = 8;
    std::vector<std::uint64_t> offsets;
    bool have_base = false;
    std::uint64_t where = 0;  // the address that the next bitmap starts at
    for (std::size_t i = 0; i < entries.size(); ++i) {
        const std::uint64_t e = entries[i];
        if ((e & 1) == 0) {
            offsets.push_back(e);
            where = e + word;
            have_base = true;
            continue;
        }
        if (!have_base) {
            return std::unexpected(LoadError{LoadErrorKind::relocation,
                                             ".relr.dyn starts with a bitmap instead of an address",
                                             file_offset + i * word});
        }
        for (unsigned bit = 1; bit < 64; ++bit) {
            if (((e >> bit) & 1) != 0) offsets.push_back(where + (bit - 1) * word);
        }
        where += 63 * word;
    }
    return offsets;
}

}  // namespace ufork::elf
