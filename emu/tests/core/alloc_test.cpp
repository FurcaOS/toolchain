#include <catch2/catch_test_macros.hpp>

#include "ufork/core/machine.hpp"

using namespace ufork;

TEST_CASE("basic memory allocation (core.rs)", "[core][alloc]") {
    Machine m;
    const Raw top_before = m.ram_top();
    const auto m1 = m.reserve(Quad{PAIR_T, fix(1), fix(1), UNDEF});
    REQUIRE(m1.has_value());
    CHECK(m1->is_ram());
    const auto m2 = m.reserve(Quad{PAIR_T, fix(2), fix(2), UNDEF}).value();
    const auto m3 = m.reserve(Quad{PAIR_T, fix(3), fix(3), UNDEF}).value();
    m.release(m2);
    m.release(m3);
    CHECK(m.free_count() == 2);
    const auto m4 = m.reserve(Quad{PAIR_T, fix(4), fix(4), UNDEF}).value();
    CHECK(m4 == m3);  // the head of the free list
    CHECK(m.ram_top() - top_before == 3);
    CHECK(m.free_count() == 1);
    CHECK(m.get(m4)[X] == fix(4));
    CHECK(m.get(m2)[T] == FREE_T);
    CHECK(m.fault() == E_OK);
}

TEST_CASE("RAM grows from ram_init up to ram_max", "[core][alloc]") {
    Config c;
    c.ram_init = 32;
    c.ram_max = 100;
    Machine m{c};
    CHECK(m.ram_size() == 32);
    std::vector<Word> words;
    for (int i = 0; i < 100 - 16; ++i) {
        const auto w = m.reserve(Quad{PAIR_T, fix(i), NIL, UNDEF});
        REQUIRE(w.has_value());
        words.push_back(*w);
    }
    CHECK(m.ram_size() == 100);
    CHECK(m.ram_top() == 100);
    CHECK_FALSE(m.reserve(Quad{PAIR_T, fix(0), NIL, UNDEF}).has_value());  // E_NO_MEM
    for (int i = 0; i < static_cast<int>(words.size()); ++i) {
        CHECK(m.get(words[static_cast<std::size_t>(i)])[X] == fix(i));
    }
    m.release(words[10]);
    CHECK(m.reserve(Quad{PAIR_T, fix(7), NIL, UNDEF}) == words[10]);
}

TEST_CASE("moving RAM on every allocation keeps its contents", "[core][alloc]") {
    Config c;
    c.ram_init = 16;
    c.move_ram_on_alloc = true;
    Machine m{c};
    Word list = NIL;
    for (int i = 0; i < 50; ++i)
        list = m.reserve(Quad{PAIR_T, fix(i), list, UNDEF}).value();
    int n = 49;
    for (Word p = list; m.typeq(PAIR_T, p); p = m.cdr(p))
        CHECK(m.car(p) == fix(n--));
    CHECK(n == -1);
}

TEST_CASE("releasing a reserved quad or a free quad", "[core][alloc]") {
    Machine m;
    m.release(MEMORY);
    CHECK(m.fault() == E_BOUNDS);
    m.clear_fault();
    const auto p = m.reserve(Quad{PAIR_T, NIL, NIL, UNDEF}).value();
    m.release(p);
    m.release(p);  // a second release changes nothing
    CHECK(m.free_count() == 1);
}
