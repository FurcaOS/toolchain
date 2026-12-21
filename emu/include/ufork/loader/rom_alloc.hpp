// The ROM allocator of operating-system mode (design §6.2): free extents of
// ROM from quad 16 up to the configured maximum, allocated first fit.
#pragma once

#include <expected>
#include <map>
#include <optional>

#include "ufork/load_error.hpp"
#include "ufork/word.hpp"

namespace ufork {

class RomAllocator {
public:
    // Everything from `begin` up to `end` is free.
    RomAllocator(Raw begin, Raw end);

    // The lowest free range of `n` quads at or above `from`; a LoadError
    // giving the needed and the largest free size if there is none.
    [[nodiscard]] std::expected<Raw, LoadError> allocate(Raw n, Raw from = 0);
    // Takes `n` quads at `base`, which must be free.
    [[nodiscard]] bool take(Raw base, Raw n);
    // Returns `n` quads at `base`, merging them with free neighbours.
    void release(Raw base, Raw n);

    [[nodiscard]] bool is_free(Raw q) const noexcept;
    [[nodiscard]] Raw largest_free() const noexcept;
    [[nodiscard]] const std::map<Raw, Raw>& extents() const noexcept { return free_; }

private:
    std::map<Raw, Raw> free_;  // base -> size, never adjacent
};

}  // namespace ufork
