// The garbage collector: non-moving, stop-the-world mark and sweep with the
// roots of uFork's vm.md (emulator design P3). It runs only between
// instructions: after a transaction ends, every GC_CHECK_STEPS instructions
// inside a long one, and before run_loop returns idle. Between instructions
// the running continuation, with its stack and its event, is in the
// continuation queue, so the roots hold everything that is live.
#include <algorithm>
#include <vector>

#include "ufork/core/machine.hpp"

namespace ufork {

void Machine::gc_collect() noexcept {
    const Raw top = ram_top();
    std::vector<bool> marked(top, false);
    std::vector<Raw> todo;
    std::fill(rom_marks_.begin(), rom_marks_.end(), std::uint8_t{0});
    const auto visit = [&](Word w) {
        if (w.is_rom()) {
            mark_rom(w.ofs());
            return;
        }
        if (!w.is_ram() && !w.is_cap()) return;  // fixnums
        const Raw o = w.ofs();
        if (o < RAM_BASE_OFS || o >= top || marked[o]) return;
        marked[o] = true;
        todo.push_back(o);
    };
    // Roots: the reserved RAM (queues, device actors, quota, root sponsor,
    // the stub chain), except the free list, which the sweep rebuilds.
    for (Raw o = 0; o < RAM_BASE_OFS; ++o) {
        for (std::size_t f = 0; f < 4; ++f) {
            if (o == MEMORY.ofs() && f == X) continue;
            visit(ram_[o][f]);
        }
    }
    for (const Word w : gc_extra_roots())
        visit(w);
    while (!todo.empty()) {
        const Quad q = ram_[todo.back()];
        todo.pop_back();
        for (const Word w : q)
            visit(w);
    }
    // Sweep from the top down, so that the free list ascends.
    Word free = NIL;
    std::int64_t count = 0;
    for (Raw o = top; o-- > RAM_BASE_OFS;) {
        if (marked[o]) continue;
        if (ram_[o][T] == PROXY_T) drop_proxy(Word::ram(o));
        ram_[o] = Quad{FREE_T, UNDEF, UNDEF, free};
        free = Word::ram(o);
        ++count;
    }
    ram_[MEMORY.ofs()][X] = free;
    ram_[MEMORY.ofs()][Y] = fix(count);
    ++gc_count_;
    if (after_gc_) after_gc_();
}

void Machine::set_rom_ranges(std::vector<RomRange> ranges) {
    rom_ranges_ = std::move(ranges);
    rom_marks_.assign(rom_ranges_.size(), 0);
}

// A binary search of the ranges, sorted by base.
void Machine::mark_rom(Raw ofs) noexcept {
    auto it = std::upper_bound(rom_ranges_.begin(), rom_ranges_.end(), ofs,
                               [](Raw o, const RomRange& r) { return o < r.base; });
    if (it == rom_ranges_.begin()) return;
    --it;
    if (ofs - it->base < it->quads)
        rom_marks_[static_cast<std::size_t>(it - rom_ranges_.begin())] = 1;
}

// Collects when fewer than 1/divisor of the used RAM is free. After a
// collection that left too little free, the next waits until RAM has grown
// by another 1/divisor, so a large live heap is not marked after every
// transaction. Near the maximum, where RAM cannot grow by that much, it
// waits until half of what the last collection left is used, and no longer
// than until the margin for one check is reached, where waiting would end
// in E_NO_MEM.
void Machine::gc_maybe() noexcept {
    const Raw top = ram_top();
    const Raw used = top - RAM_BASE_OFS;
    const auto div = static_cast<Raw>(config_.gc_free_divisor);
    if (div == 0 || static_cast<Raw>(free_count()) * div >= used) return;
    // What GC_CHECK_STEPS instructions of a long transaction allocate before
    // the next check, which native code may delay to the end of a path.
    constexpr Raw CHECK_MARGIN = 4 * (GC_CHECK_STEPS + NATIVE_PATH_STEPS);
    // Handlers that are ahead may have made RAM larger than its maximum.
    const Raw max = std::max(static_cast<Raw>(config_.ram_max), top);
    const bool near_max = top + std::max<Raw>(max / div, CHECK_MARGIN) >= max;
    const auto available = [&] { return static_cast<Raw>(free_count()) + (max - ram_top()); };
    if (near_max ? available() >= std::max(gc_next_available_, CHECK_MARGIN) : top < gc_next_top_)
        return;
    gc_collect();
    gc_next_top_ = top + top / div;
    gc_next_available_ = available() / 2;
}

}  // namespace ufork
