// The JIT compiler's model of the stack, without code generation: a random
// sequence of stack instructions, written back to an array of cells, must
// give the stack that the instructions describe.
#include <catch2/catch_test_macros.hpp>

#include <random>

#include "stack_model.hpp"

using namespace ufork;
using namespace ufork::jit;

namespace {

StackModel with_cells(int n) {
    StackModel m;
    m.take(n);
    return m;
}

}  // namespace

TEST_CASE("roll moves one item", "[jit][model]") {
    StackModel m = with_cells(4);
    m.roll(3);
    CHECK(m.items == std::vector<Value>{Value::in_cell(2), Value::in_cell(0), Value::in_cell(1),
                                        Value::in_cell(3)});
    m.roll(-3);
    CHECK(m.items == with_cells(4).items);
    m.roll(0);
    m.roll(1);
    m.roll(-1);
    CHECK(m.items == with_cells(4).items);
}

TEST_CASE("an unchanged stack needs no writes", "[jit][model]") {
    const WriteBack p = plan_write_back(with_cells(5));
    CHECK(p.allocations == 0);
    for (int i = 0; i < 5; ++i) {
        const auto& item = p.items[static_cast<std::size_t>(i)];
        CHECK(item.cell == i);
        CHECK_FALSE(item.store_value);
        CHECK_FALSE(item.store_link);
    }
}

TEST_CASE("a replaced top reuses its cell", "[jit][model]") {
    StackModel m = with_cells(2);
    (void)m.pop();
    m.push(Value::constant(fix(7)));
    const WriteBack p = plan_write_back(m);
    CHECK(p.allocations == 0);
    CHECK(p.items[0].cell == 0);
    CHECK(p.items[0].store_value);
    CHECK_FALSE(p.items[0].store_link);
}

TEST_CASE("a copy allocates one quad", "[jit][model]") {
    StackModel m = with_cells(2);
    m.push(m.items[1]);
    const WriteBack p = plan_write_back(m);
    CHECK(p.allocations == 1);
    CHECK(p.items[0].cell == WriteBack::NEW);
    CHECK(p.items[2].cell == 1);
}

TEST_CASE("writing back gives the stack of the model", "[jit][model]") {
    std::mt19937 rng{1};
    const auto below = [&rng](int n) { return static_cast<int>(rng() % static_cast<unsigned>(n)); };
    for (int round = 0; round < 20000; ++round) {
        // Cell c holds the value 100 + c and links to c + 1.
        constexpr int CELLS = 12;
        StackModel m;
        std::vector<int> expected;
        for (int c = 0; c < CELLS; ++c)
            expected.push_back(100 + c);
        int fresh = 200;
        for (int n = below(12); n > 0; --n) {
            const int k = 1 + below(5);
            if (m.cells_for(k) > CELLS) continue;
            m.take(k);
            const auto begin = expected.begin();
            switch (below(4)) {
                case 0:
                    m.push(m.items[static_cast<std::size_t>(k) - 1]);
                    expected.insert(begin, expected[static_cast<std::size_t>(k) - 1]);
                    break;
                case 1:
                    m.roll(k);
                    std::rotate(begin, begin + k - 1, begin + k);
                    break;
                case 2:
                    (void)m.pop();
                    expected.erase(begin);
                    break;
                default:
                    m.push(Value::constant(fix(fresh)));
                    expected.insert(begin, fresh++);
                    break;
            }
        }
        const WriteBack p = plan_write_back(m);
        REQUIRE(p.items.size() == m.items.size());
        struct Cell {
            int value;
            int link;
        };
        std::vector<Cell> cells;
        for (int c = 0; c < CELLS; ++c)
            cells.push_back({100 + c, c + 1});
        std::vector<int> cell_of(p.items.size());
        int allocated = 0;
        for (std::size_t i = p.items.size(); i-- > 0;) {
            cell_of[i] = p.items[i].cell == WriteBack::NEW ? 50 + allocated++ : p.items[i].cell;
        }
        CHECK(allocated == p.allocations);
        cells.resize(static_cast<std::size_t>(50 + allocated), {-1, -1});
        for (std::size_t i = p.items.size(); i-- > 0;) {
            const Value& v = m.items[i];
            Cell& cell = cells[static_cast<std::size_t>(cell_of[i])];
            if (p.items[i].store_value) {
                cell.value = v.kind == Value::Kind::cell
                                 ? 100 + v.n
                                 : static_cast<int>(Word::from_raw(v.raw).fix());
            }
            if (p.items[i].store_link) {
                cell.link = i + 1 < p.items.size() ? cell_of[i + 1] : m.taken;
            }
        }
        int at = cell_of.empty() ? m.taken : cell_of[0];
        std::vector<int> got;
        while (at != CELLS && got.size() <= expected.size()) {
            got.push_back(cells[static_cast<std::size_t>(at)].value);
            at = cells[static_cast<std::size_t>(at)].link;
        }
        REQUIRE(got == expected);
    }
}
