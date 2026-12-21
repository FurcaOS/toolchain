// Unloading shared objects (addendum A §10.2): after a collection, the files
// that no word of RAM points into and that no loaded file needs leave the
// machine.
#include <algorithm>

#include "ufork/loader/loader.hpp"

namespace ufork {

void Loader::unload_unreached() {
    const std::size_t n = map_.size();
    std::vector<bool> keep(n, false);
    const auto& ranges = m_.rom_ranges();
    for (std::size_t r = 0; r < ranges.size(); ++r) {
        if (ranges[r].id < n && m_.rom_marks()[r] != 0) keep[ranges[r].id] = true;
    }
    for (std::size_t i = 0; i < n; ++i)
        keep[i] = keep[i] || map_[i].is_static;
    // A file goes when no remaining file needs it; going may free the files
    // it needed, so repeat until nothing changes.
    std::vector<bool> gone(n, false);
    std::vector<std::size_t> order;
    for (bool changed = true; changed;) {
        changed = false;
        for (std::size_t i = n; i-- > 0;) {
            if (gone[i] || keep[i]) continue;
            bool needed = false;
            for (std::size_t j = 0; j < n && !needed; ++j) {
                needed = j != i && !gone[j] &&
                         std::find(map_[j].needed.begin(), map_[j].needed.end(), map_[i].name) !=
                             map_[j].needed.end();
            }
            if (needed) continue;
            gone[i] = true;
            order.push_back(i);
            changed = true;
        }
    }
    if (order.empty()) return;
    for (const std::size_t i : order)
        unload(map_[i]);
    std::vector<LoadedFile> left;
    left.reserve(n - order.size());
    for (std::size_t i = 0; i < n; ++i) {
        if (!gone[i]) left.push_back(std::move(map_[i]));
    }
    map_ = std::move(left);
    sync_ranges();
}

// Takes the file out of the module and symbol maps and frees its ROM; its
// build id goes with its load-map entry.
void Loader::unload(const LoadedFile& f) {
    std::erase_if(modules_, [&](const auto& e) { return e.second == f.name; });
    if (!f.is_program) {
        for (const auto& sym : f.dynsyms) {
            if (sym.bind == elf::STB_LOCAL || sym.shndx == elf::SHN_UNDEF) continue;
            if (sym.type == elf::STT_FUNC || sym.type == elf::STT_OBJECT) symbols_.erase(sym.name);
        }
        for (const auto& [name, base] : f.tags)
            tag_symbols_.erase(name);
    }
    m_.rom_clear(f.base, f.quads);
    rom_.release(f.base, f.quads);
}

std::optional<Num> Loader::kept_tags(const elf::Symbol& sym) const {
    const bool fixed = sym.shndx == elf::SHN_ABS;
    for (const auto& [base, block] : tags_) {
        if (block.name != sym.name || block.size != static_cast<Num>(sym.size) ||
            block.fixed != fixed || (fixed && base != static_cast<Num>(sym.value))) {
            continue;
        }
        const bool loaded = std::any_of(map_.begin(), map_.end(),
                                        [&](const LoadedFile& f) { return f.name == block.file; });
        if (!loaded) return base;
    }
    return std::nullopt;
}

}  // namespace ufork
