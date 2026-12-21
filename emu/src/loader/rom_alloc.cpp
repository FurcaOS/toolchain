#include "ufork/loader/rom_alloc.hpp"

#include <algorithm>
#include <string>

namespace ufork {

RomAllocator::RomAllocator(Raw begin, Raw end) {
    if (end > begin) free_.emplace(begin, end - begin);
}

std::expected<Raw, LoadError> RomAllocator::allocate(Raw n, Raw from) {
    for (const auto& [base, size] : free_) {
        const Raw start = std::max(base, from);
        if (start >= base + size || base + size - start < n) continue;
        if (!take(start, n)) break;
        return start;
    }
    return std::unexpected(LoadError{LoadErrorKind::rom,
                                     "ROM is exhausted: " + std::to_string(n) +
                                         " quads needed, the largest free range has " +
                                         std::to_string(largest_free()),
                                     std::nullopt});
}

bool RomAllocator::take(Raw base, Raw n) {
    if (n == 0) return true;
    auto it = free_.upper_bound(base);
    if (it == free_.begin()) return false;
    --it;
    const auto [fbase, fsize] = *it;
    if (base < fbase || base + n > fbase + fsize || base + n < base) return false;
    free_.erase(it);
    if (base > fbase) free_.emplace(fbase, base - fbase);
    if (base + n < fbase + fsize) free_.emplace(base + n, fbase + fsize - base - n);
    return true;
}

void RomAllocator::release(Raw base, Raw n) {
    if (n == 0) return;
    Raw b = base;
    Raw s = n;
    auto next = free_.lower_bound(base);
    if (next != free_.end() && next->first == b + s) {  // merge with the next extent
        s += next->second;
        next = free_.erase(next);
    }
    if (next != free_.begin()) {
        auto prev = std::prev(next);
        if (prev->first + prev->second == b) {  // merge with the previous extent
            b = prev->first;
            s += prev->second;
            free_.erase(prev);
        }
    }
    free_.emplace(b, s);
}

bool RomAllocator::is_free(Raw q) const noexcept {
    auto it = free_.upper_bound(q);
    if (it == free_.begin()) return false;
    --it;
    return q < it->first + it->second;
}

Raw RomAllocator::largest_free() const noexcept {
    Raw best = 0;
    for (const auto& [base, size] : free_)
        best = std::max(best, size);
    return best;
}

}  // namespace ufork
