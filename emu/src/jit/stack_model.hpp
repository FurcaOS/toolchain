// The JIT compiler's model of the uFork stack along one path of a unit, and
// the plan that writes it back (emulator design §7.6).
//
// The stack in RAM is a list of pairs, its cells, numbered from 0 at the
// top as the unit was entered. No program can reach a cell itself, only the
// value in it, so the cells may be relinked and reused.
#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "ufork/word.hpp"

namespace ufork::jit {

struct Value {
    enum class Kind : std::uint8_t {
        constant,  // `raw`
        reg,       // register `n`
        cell,      // still in cell `n`, as it was at the entry
    };
    Kind kind = Kind::constant;
    bool is_fix = false;  // known to be a fixnum
    Raw raw = 0;
    int n = 0;

    [[nodiscard]] static Value constant(Word w) { return {Kind::constant, w.is_fix(), w.raw, 0}; }
    [[nodiscard]] static Value in_reg(int r, bool fix = false) { return {Kind::reg, fix, 0, r}; }
    [[nodiscard]] static Value in_cell(int c) { return {Kind::cell, false, 0, c}; }
    friend bool operator==(const Value&, const Value&) = default;
};

// The stack: `items`, the top first, and below them the cells from `taken`.
struct StackModel {
    std::vector<Value> items;
    int taken = 0;

    // How many cells must exist so that `n` items can be named.
    [[nodiscard]] int cells_for(int n) const {
        return taken + std::max(0, n - static_cast<int>(items.size()));
    }
    void take(int n) {
        while (static_cast<int>(items.size()) < n)
            items.push_back(Value::in_cell(taken++));
    }
    void push(Value v) { items.insert(items.begin(), v); }
    Value pop() {
        const Value v = items.front();
        items.erase(items.begin());
        return v;
    }
    // core.rs stack_roll on a stack that is deep enough.
    void roll(int n) {
        if (n > 1) std::rotate(items.begin(), items.begin() + (n - 1), items.begin() + n);
        if (n < -1) std::rotate(items.begin(), items.begin() + 1, items.begin() + -n);
    }
};

// How to turn the cells of the entry into the stack of the model: the cell
// of each item, from the top, and what has to be written into it.
struct WriteBack {
    static constexpr int NEW = -1;  // a quad from the free list
    struct Item {
        int cell = NEW;
        bool store_value = false;
        bool store_link = false;  // to the next item's cell, or to cell `taken`
    };
    std::vector<Item> items;
    int allocations = 0;
};

[[nodiscard]] inline WriteBack plan_write_back(const StackModel& m) {
    const int count = static_cast<int>(m.items.size());
    WriteBack plan;
    plan.items.resize(m.items.size());
    std::vector<bool> used(static_cast<std::size_t>(m.taken), false);
    // A value still in its cell stays there; of several copies, the deepest.
    for (int i = count; i-- > 0;) {
        const Value& v = m.items[static_cast<std::size_t>(i)];
        if (v.kind != Value::Kind::cell || used[static_cast<std::size_t>(v.n)]) continue;
        used[static_cast<std::size_t>(v.n)] = true;
        plan.items[static_cast<std::size_t>(i)].cell = v.n;
    }
    // Other values reuse cells whose values are gone, best the one that
    // already links to the next item.
    int next = m.taken;
    for (int i = count; i-- > 0;) {
        WriteBack::Item& item = plan.items[static_cast<std::size_t>(i)];
        if (item.cell == WriteBack::NEW) {
            item.store_value = true;
            int cell = WriteBack::NEW;
            if (next > 0 && !used[static_cast<std::size_t>(next) - 1]) {
                cell = next - 1;
            } else {
                for (int c = m.taken; c-- > 0;) {
                    if (!used[static_cast<std::size_t>(c)]) {
                        cell = c;
                        break;
                    }
                }
            }
            if (cell == WriteBack::NEW) {
                ++plan.allocations;
            } else {
                used[static_cast<std::size_t>(cell)] = true;
            }
            item.cell = cell;
        }
        item.store_link = item.cell == WriteBack::NEW || item.cell + 1 != next;
        next = item.cell;
    }
    return plan;
}

}  // namespace ufork::jit
