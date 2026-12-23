// The words expected here are those of the LLVM assembler (llvm-mc) for the
// instruction in the comment.
#include <catch2/catch_test_macros.hpp>

#include "ufork/jit/a64.hpp"

using namespace ufork::jit::a64;

TEST_CASE("encodes moves, constants and arithmetic", "[jit][a64]") {
    CHECK(movz(Reg{3}, 0x1234) == 0xD2824683U);                  // movz x3, #0x1234
    CHECK(movz(Reg{30}, 0xFFFF, 48) == 0xD2FFFFFEU);             // movz x30, #0xffff, lsl #48
    CHECK(movk(Reg{0}, 1, 16) == 0xF2A00020U);                   // movk x0, #1, lsl #16
    CHECK(movk(Reg{17}, 0xBEEF, 32) == 0xF2D7DDF1U);             // movk x17, #0xbeef, lsl #32
    CHECK(movn(Reg{5}, 0) == 0x92800005U);                       // movn x5, #0
    CHECK(movn(Reg{5}, 7, 32) == 0x92C000E5U);                   // movn x5, #7, lsl #32
    CHECK(mov(Reg{1}, Reg{29}) == 0xAA1D03E1U);                  // mov x1, x29
    CHECK(add(Reg{1}, Reg{2}, Reg{3}) == 0x8B030041U);           // add x1, x2, x3
    CHECK(add(Reg{16}, Reg{20}, Reg{24}, 5) == 0x8B181690U);     // add x16, x20, x24, lsl #5
    CHECK(sub(Reg{28}, Reg{27}, Reg{26}) == 0xCB1A037CU);        // sub x28, x27, x26
    CHECK(subs(Reg{4}, Reg{5}, Reg{6}, 63) == 0xEB06FCA4U);      // subs x4, x5, x6, lsl #63
    CHECK(cmp(Reg{16}, Reg{9}, 1) == 0xEB09061FU);               // cmp x16, x9, lsl #1
    CHECK(madd(Reg{1}, Reg{2}, Reg{3}, Reg{4}) == 0x9B031041U);  // madd x1, x2, x3, x4
    CHECK(msub(Reg{1}, Reg{2}, Reg{3}, Reg{4}) == 0x9B039041U);  // msub x1, x2, x3, x4
    CHECK(mul(Reg{7}, Reg{8}, Reg{9}) == 0x9B097D07U);           // mul x7, x8, x9
    CHECK(sdiv(Reg{7}, Reg{8}, Reg{9}) == 0x9AC90D07U);          // sdiv x7, x8, x9
    CHECK(add(Reg{1}, Reg{2}, 4095U) == 0x913FFC41U);            // add x1, x2, #4095
    CHECK(add(Reg{29}, SP, 0U) == 0x910003FDU);                  // mov x29, sp
    CHECK(sub(SP, SP, 96U) == 0xD10183FFU);                      // sub sp, sp, #96
    CHECK(cmp(Reg{14}, 62U) == 0xF100F9DFU);                     // cmp x14, #62
}

TEST_CASE("encodes loads and stores", "[jit][a64]") {
    CHECK(ldr(Reg{0}, Reg{19}, 0) == 0xF9400260U);          // ldr x0, [x19]
    CHECK(ldr(Reg{30}, SP, 32760) == 0xF97FFFFEU);          // ldr x30, [sp, #32760]
    CHECK(str(Reg{12}, Reg{16}, 24) == 0xF9000E0CU);        // str x12, [x16, #24]
    CHECK(str(XZR, Reg{16}, 8) == 0xF900061FU);             // str xzr, [x16, #8]
    CHECK(ldr(Reg{16}, Reg{16}, Reg{17}) == 0xF8716A10U);   // ldr x16, [x16, x17]
    CHECK(ldp(Reg{1}, Reg{2}, Reg{14}, 8) == 0xA94089C1U);  // ldp x1, x2, [x14, #8]
    CHECK(ldp(Reg{19}, Reg{20}, SP, -512) == 0xA96053F3U);  // ldp x19, x20, [sp, #-512]
    CHECK(stp(Reg{27}, Reg{28}, SP, 504) == 0xA91FF3FBU);   // stp x27, x28, [sp, #504]
    CHECK(stp(Reg{17}, XZR, Reg{16}, 16) == 0xA9017E11U);   // stp x17, xzr, [x16, #16]
}

TEST_CASE("encodes logic, shifts and bit fields", "[jit][a64]") {
    CHECK(and_(Reg{1}, Reg{2}, Reg{3}) == 0x8A030041U);               // and x1, x2, x3
    CHECK(orr(Reg{1}, Reg{2}, Reg{3}, 7) == 0xAA031C41U);             // orr x1, x2, x3, lsl #7
    CHECK(eor(Reg{1}, Reg{2}, Reg{3}) == 0xCA030041U);                // eor x1, x2, x3
    CHECK(and_(Reg{1}, Reg{2}, std::uint64_t{0xFF}) == 0x92401C41U);  // and x1, x2, #0xff
    CHECK(and_(Reg{1}, Reg{2}, ~(std::uint64_t{1} << 62)) ==
          0x9241F841U);  // and x1, x2, #0xbfffffffffffffff
    CHECK(orr(Reg{1}, Reg{2}, std::uint64_t{1} << 63) ==
          0xB2410041U);  // orr x1, x2, #0x8000000000000000
    CHECK(eor(Reg{1}, Reg{2}, std::uint64_t{1} << 62) ==
          0xD2420041U);  // eor x1, x2, #0x4000000000000000
    CHECK(eor(Reg{1}, Reg{2}, ~std::uint64_t{0} >> 1) ==
          0xD240F841U);  // eor x1, x2, #0x7fffffffffffffff
    CHECK(eor(Reg{1}, Reg{2}, std::uint64_t{0xF00000000000000F}) ==
          0xD2441C41U);                                         // eor x1, x2, #0xf00000000000000f
    CHECK(tst(Reg{9}, std::uint64_t{1} << 63) == 0xF241013FU);  // tst x9, #0x8000000000000000
    CHECK(lslv(Reg{1}, Reg{2}, Reg{3}) == 0x9AC32041U);         // lsl x1, x2, x3
    CHECK(lsrv(Reg{1}, Reg{2}, Reg{3}) == 0x9AC32441U);         // lsr x1, x2, x3
    CHECK(asrv(Reg{1}, Reg{2}, Reg{3}) == 0x9AC32841U);         // asr x1, x2, x3
    CHECK(lsl(Reg{1}, Reg{2}, 0) == 0xD340FC41U);               // lsl x1, x2, #0
    CHECK(lsl(Reg{1}, Reg{2}, 1) == 0xD37FF841U);               // lsl x1, x2, #1
    CHECK(lsl(Reg{1}, Reg{2}, 63) == 0xD3410041U);              // lsl x1, x2, #63
    CHECK(lsr(Reg{1}, Reg{2}, 60) == 0xD37CFC41U);              // lsr x1, x2, #60
    CHECK(asr(Reg{1}, Reg{2}, 63) == 0x937FFC41U);              // asr x1, x2, #63
    CHECK(ubfx(Reg{1}, Reg{2}, 5, 58) == 0xD345F841U);          // ubfx x1, x2, #5, #58
    CHECK(ubfx(Reg{1}, Reg{2}, 62, 1) == 0xD37EF841U);          // ubfx x1, x2, #62, #1
    CHECK(sbfx(Reg{1}, Reg{2}, 0, 63) == 0x9340F841U);          // sbfx x1, x2, #0, #63
}

TEST_CASE("encodes conditions and branches", "[jit][a64]") {
    CHECK(csel(Reg{1}, Reg{2}, Reg{3}, Cond::lt) == 0x9A83B041U);   // csel x1, x2, x3, lt
    CHECK(csinc(Reg{1}, Reg{2}, Reg{3}, Cond::hs) == 0x9A832441U);  // csinc x1, x2, x3, hs
    CHECK(cset(Reg{4}, Cond::eq) == 0x9A9F17E4U);                   // cset x4, eq
    CHECK(cset(Reg{4}, Cond::gt) == 0x9A9FD7E4U);                   // cset x4, gt
    CHECK(b(-2) == 0x17FFFFFEU);                                    // b #-8
    CHECK(b(0x1FFFFFF) == 0x15FFFFFFU);                             // b #134217724
    CHECK(bl(3) == 0x94000003U);                                    // bl #12
    CHECK(b(Cond::ls, -262144) == 0x54800009U);                     // b.ls #-1048576
    CHECK(b(Cond::ne, 262143) == 0x547FFFE1U);                      // b.ne #1048572
    CHECK(cbz(Reg{16}, 5) == 0xB40000B0U);                          // cbz x16, #20
    CHECK(cbnz(Reg{3}, -1) == 0xB5FFFFE3U);                         // cbnz x3, #-4
    CHECK(tbz(Reg{9}, 62, 8191) == 0xB6F3FFE9U);                    // tbz x9, #62, #32764
    CHECK(tbz(Reg{9}, 3, -8192) == 0x361C0009U);                    // tbz x9, #3, #-32768
    CHECK(tbnz(Reg{1}, 63, 2) == 0xB7F80041U);                      // tbnz x1, #63, #8
    CHECK(br(Reg{16}) == 0xD61F0200U);                              // br x16
    CHECK(blr(Reg{16}) == 0xD63F0200U);                             // blr x16
    CHECK(ret() == 0xD65F03C0U);                                    // ret
    CHECK(brk(1) == 0xD4200020U);                                   // brk #1
    CHECK(NOP == 0xD503201FU);                                      // nop
}

TEST_CASE("rejects operands that do not fit", "[jit][a64]") {
    CHECK_THROWS_AS(movz(Reg{0}, 0x10000), EncodingError);
    CHECK_THROWS_AS(movz(Reg{0}, 1, 8), EncodingError);
    CHECK_THROWS_AS(add(Reg{0}, Reg{0}, 4096U), EncodingError);
    CHECK_THROWS_AS(ldr(Reg{0}, Reg{0}, 4), EncodingError);
    CHECK_THROWS_AS(ldr(Reg{0}, Reg{0}, 32768), EncodingError);
    CHECK_THROWS_AS(ldp(Reg{0}, Reg{1}, Reg{2}, 512), EncodingError);
    CHECK_THROWS_AS(stp(Reg{0}, Reg{1}, Reg{2}, -520), EncodingError);
    CHECK_THROWS_AS(tst(Reg{0}, std::uint64_t{0xB}), EncodingError);
    CHECK_THROWS_AS(and_(Reg{0}, Reg{0}, std::uint64_t{0}), EncodingError);
    CHECK_THROWS_AS(and_(Reg{0}, Reg{0}, ~std::uint64_t{0}), EncodingError);
    CHECK_THROWS_AS(ubfx(Reg{0}, Reg{0}, 60, 5), EncodingError);
    CHECK_THROWS_AS(b(Cond::eq, 262144), EncodingError);
    CHECK_THROWS_AS(tbz(Reg{0}, 0, 8192), EncodingError);
    CHECK_THROWS_AS(tbz(Reg{0}, 0, -8193), EncodingError);
}

TEST_CASE("resolves labels in both directions", "[jit][a64]") {
    Assembler a;
    const Label back = a.here();
    const Label ahead = a.make_label();
    a.emit(NOP);
    a.branch(b(0), back);
    a.branch(cbz(Reg{1}, 0), ahead);
    a.branch(tbz(Reg{2}, 62, 0), back);
    a.branch(bl(0), a.external(-10));
    a.bind(ahead);
    const auto& code = a.finish();
    CHECK(code == std::vector<Code>{NOP, b(-1), cbz(Reg{1}, 3), tbz(Reg{2}, 62, -3), bl(-14)});
}

TEST_CASE("rewinding forgets code and branches", "[jit][a64]") {
    Assembler a;
    a.emit(NOP);
    const auto mark = a.mark();
    a.branch(b(0), a.make_label());  // never bound
    a.rewind(mark);
    CHECK(a.finish() == std::vector<Code>{NOP});
}

TEST_CASE("reports branches out of range and labels not bound", "[jit][a64]") {
    const auto test_branch = [](std::size_t between) {
        Assembler a;
        const Label l = a.make_label();
        a.branch(tbz(Reg{0}, 1, 0), l);
        for (std::size_t i = 0; i < between; ++i)
            a.emit(NOP);
        a.bind(l);
        (void)a.finish();
    };
    CHECK_NOTHROW(test_branch(8190));
    CHECK_THROWS_AS(test_branch(8191), EncodingError);
    Assembler a;
    a.branch(b(0), a.make_label());
    CHECK_THROWS_AS(a.finish(), EncodingError);
}
