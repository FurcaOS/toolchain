#include <catch2/catch_test_macros.hpp>

#include "ufork/core/machine.hpp"

using namespace ufork;

TEST_CASE("the reserved ROM quads", "[core][memory]") {
    const Machine m;
    REQUIRE(m.rom_size() == 16);
    CHECK(m.get(UNDEF) == Quad{UNDEF, UNDEF, UNDEF, UNDEF});
    CHECK(m.get(EMPTY_DQ) == Quad{PAIR_T, NIL, NIL, UNDEF});
    CHECK(m.get(TYPE_T) == Quad{TYPE_T, fix(1), UNDEF, UNDEF});
    CHECK(m.get(FIXNUM_T) == Quad{TYPE_T, UNDEF, UNDEF, UNDEF});
    CHECK(m.get(INSTR_T) == Quad{TYPE_T, fix(3), UNDEF, UNDEF});
    CHECK(m.get(FWD_REF_T) == Quad{TYPE_T, fix(-1), UNDEF, UNDEF});
    CHECK(m.get(FREE_T) == Quad{TYPE_T, fix(0), UNDEF, UNDEF});
    CHECK(m.fault() == E_OK);
}

TEST_CASE("the reserved RAM", "[core][memory]") {
    Config c;
    c.quota_memory = 100;
    c.quota_events = 10;
    c.quota_cycles = 1000;
    const Machine m{c};
    CHECK(m.get(MEMORY) == Quad{Word::ram(16), NIL, fix(0), NIL});
    CHECK(m.ram_top() == 16);
    CHECK(m.get(DDEQUE) == Quad{NIL, NIL, NIL, NIL});
    CHECK(m.get(device_cap(0)) == Quad{ACTOR_T, fix(0), NIL, UNDEF});
    CHECK(device_cap(0) == Word::cap(2));
    CHECK(device_cap(11) == Word::cap(0xD));
    CHECK(m.get(Word::ram(0xD)) == Quad{ACTOR_T, fix(11), NIL, UNDEF});
    CHECK(m.get(QUOTA) == Quad{fix(100), fix(10), fix(1000), UNDEF});
    CHECK(m.get(SPONSOR) == Quad{SPONSOR_T, QUOTA, UNDEF, NIL});
    CHECK(m.ram_size() == Config{}.ram_init);
}

TEST_CASE("an out-of-bounds read records E_BOUNDS", "[core][memory]") {
    Machine m;
    CHECK(m.get(Word::ram(16)) == Quad{UNDEF, UNDEF, UNDEF, UNDEF});  // above the top
    CHECK(m.fault() == E_BOUNDS);
    m.clear_fault();
    CHECK(m.x(Word::rom(1000)) == UNDEF);
    CHECK(m.fault() == E_BOUNDS);
    m.clear_fault();
    CHECK(m.t(fix(3)) == UNDEF);  // not a pointer
    CHECK(m.fault() == E_BOUNDS);
    m.clear_fault();
    m.set_x(Word::rom(5), fix(1));  // ROM is never written by the machine
    CHECK(m.fault() == E_BOUNDS);
    CHECK(m.get(TYPE_T)[X] == fix(1));
}

TEST_CASE("a capability reads the actor it opens", "[core][memory]") {
    const Machine m;
    CHECK(m.get(device_cap(3))[X] == fix(3));
    CHECK(m.typeq(ACTOR_T, device_cap(3)));
    CHECK_FALSE(m.typeq(ACTOR_T, Word::ram(5)));
    CHECK(m.typeq(FIXNUM_T, fix(-1)));
    CHECK(m.typeq(PAIR_T, EMPTY_DQ));
    CHECK(m.car(EMPTY_DQ) == NIL);
    CHECK(m.cdr(fix(1)) == UNDEF);
}

TEST_CASE("loaders write ROM within its maximum", "[core][memory]") {
    Config c;
    c.rom_max = 20;
    Machine m{c};
    const std::array<Quad, 2> two{Quad{INSTR_T, fix(15), fix(1), UNDEF},
                                  Quad{PAIR_T, fix(1), NIL, UNDEF}};
    CHECK(m.rom_write(16, two) == E_OK);
    CHECK(m.rom_size() == 18);
    CHECK(m.get(Word::rom(17))[X] == fix(1));
    CHECK(m.rom_write(19, two) == E_NO_MEM);
    CHECK(m.rom_write(18, two) == E_OK);
    m.rom_clear(18, 2);
    CHECK(m.rom_size() == 18);
}
