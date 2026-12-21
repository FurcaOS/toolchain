// The garbage collector: non-moving, stop-the-world mark and sweep with the
// roots of uFork's vm.md (emulator design P3). It runs only between
// instructions: after a transaction ends, and before run_loop returns idle.
#include <vector>

#include "ufork/core/machine.hpp"

namespace ufork {

void Machine::gc_collect() noexcept {
    const Raw top = ram_top();
    std::vector<bool> marked(top, false);
    std::vector<Raw> todo;
    const auto visit = [&](Word w) {
        if (!w.is_ram() && !w.is_cap()) return;  // ROM pointers and fixnums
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
}

// Collects when fewer than 1/divisor of the used RAM is free. After a
// collection that left too little free, the next waits until RAM has grown
// by another 1/divisor, so a large live heap is not marked after every
// transaction.
void Machine::gc_maybe() noexcept {
    const Raw top = ram_top();
    const Raw used = top - RAM_BASE_OFS;
    const auto div = static_cast<Raw>(config_.gc_free_divisor);
    if (div == 0 || static_cast<Raw>(free_count()) * div >= used) return;
    if (top < gc_next_top_) return;
    gc_collect();
    gc_next_top_ = top + top / div;
}

std::vector<Word> Machine::gc_extra_roots() const {
    return {};
}

}  // namespace ufork
