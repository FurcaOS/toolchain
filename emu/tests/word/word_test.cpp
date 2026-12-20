#include <catch2/catch_test_macros.hpp>

#include "ufork/error.hpp"
#include "ufork/word.hpp"

using namespace ufork;

TEST_CASE("fixnums round-trip at the edges of the 63-bit range", "[word]") {
    for (Num n : {Num{0}, Num{1}, Num{-1}, Num{42}, Num{-42}, FIX_MIN, FIX_MAX}) {
        const Word w = Word::from_fix(n);
        CHECK(w.is_fix());
        CHECK_FALSE(w.is_ptr());
        CHECK_FALSE(w.is_cap());
        CHECK(w.fix() == n);
    }
}

TEST_CASE("the fixnum -1 is all ones", "[word]") {
    const Word w = fix(-1);
    CHECK(w.raw == 0xFFFF'FFFF'FFFF'FFFF);
    CHECK(Word::from_raw(0xFFFF'FFFF'FFFF'FFFF).fix() == -1);
}

TEST_CASE("fixnum encodings of the edges", "[word]") {
    CHECK(fix(0).raw == 0x8000'0000'0000'0000);
    CHECK(fix(FIX_MAX).raw == 0xBFFF'FFFF'FFFF'FFFF);
    CHECK(fix(FIX_MIN).raw == 0xC000'0000'0000'0000);
    CHECK(fix(FIX_MAX + 1) == fix(FIX_MIN));  // wraps modulo 2^63
}

TEST_CASE("pointer and capability encodings", "[word]") {
    const Word r = Word::rom(0x10);
    CHECK(r.raw == 0x10);
    CHECK(r.is_rom());
    CHECK(r.is_ptr());
    CHECK(r.ofs() == 0x10);

    const Word m = Word::ram(6);
    CHECK(m.raw == 0x4000'0000'0000'0006);
    CHECK(m.is_ram());
    CHECK(m.is_ptr());
    CHECK_FALSE(m.is_cap());

    const Word c = Word::cap(6);
    CHECK(c.raw == 0x6000'0000'0000'0006);
    CHECK(c.is_cap());
    CHECK_FALSE(c.is_ptr());
    CHECK(c.ofs() == m.ofs());
    CHECK(c != m);
}

TEST_CASE("the never-made patterns have no type", "[word]") {
    for (Raw top : {Raw{0x1}, Raw{0x2}, Raw{0x3}, Raw{0x5}, Raw{0x7}}) {
        const Word w = Word::from_raw((top << 60) | 5);
        CHECK_FALSE(w.is_fix());
        CHECK_FALSE(w.is_rom());
        CHECK_FALSE(w.is_ram());
        CHECK_FALSE(w.is_cap());
        CHECK_FALSE(w.is_ptr());
    }
}

TEST_CASE("reserved quads and op-codes", "[word]") {
    CHECK(UNDEF.raw == 0);
    CHECK(INSTR_T.raw == 0xB);
    CHECK(FREE_T.raw == ROM_BASE_OFS - 1);
    CHECK(fix(static_cast<Num>(Op::end)).raw == 0x8000'0000'0000'000F);
    CHECK(fix(static_cast<Num>(EndOp::abort)) == fix(-1));
}

TEST_CASE("error names", "[word]") {
    CHECK(error_name(E_OK) == "E_OK");
    CHECK(error_name(E_CPU_LIM) == "E_CPU_LIM");
    CHECK(error_name(E_ABORT) == "E_ABORT");
    CHECK(error_name(-99) == "E_?");
}
