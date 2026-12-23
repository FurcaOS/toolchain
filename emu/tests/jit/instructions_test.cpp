// Each instruction with each kind of operand, with and without the JIT
// compiler. The operands come from the message, so they are in registers and
// nothing is known of them; or they are constants of the unit; or they were
// left on the stack by another unit.
#include <catch2/catch_test_macros.hpp>

#include <array>
#include <vector>

#include "support/differential.hpp"
#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

enum class From { message, constants, stack };
constexpr std::array<From, 3> EVERYWHERE{From::message, From::constants, From::stack};

struct Step {
    Op op;
    Word imm;
};

const Word DATA = Word::rom(0x100);  // a quad of a type of its own, no instruction

// Runs `code` with `operands` on the stack, the first on top. `native` says
// whether native code must execute all of it.
void check(const std::vector<Step>& code, const std::vector<Word>& operands, bool native = true) {
    for (const From from : EVERYWHERE) {
        QuadBuilder b;
        b.push(fix(1001)).push(fix(1002));  // below the operands
        for (std::size_t i = operands.size(); i-- > 0;) {
            if (from == From::message) {
                b.op(Op::msg, fix(static_cast<Num>(i) + 1));
            } else {
                b.push(operands[i]);
            }
        }
        int steps = static_cast<int>(2 + operands.size() + code.size());
        if (from == From::stack) {  // native code never holds an `actor`
            b.op(Op::actor, ActorOp::self).op(Op::drop, fix(1));
            steps += 2;
        }
        for (const Step& s : code)
            b.op(s.op, s.imm);
        b.end_commit();
        Config c;
        c.ram_init = 256;
        c.jit_threshold = 1;
        c.jit_checked = true;
        c.jit_code_limit = 1 << 16;
        const test::Pair p = test::run_both(
            c,
            [&](Machine& m) {
                b.load(m);
                const Quad data{Word::rom(0x101), fix(7), fix(8), fix(9)};
                const Quad type{TYPE_T, fix(3), UNDEF, UNDEF};
                REQUIRE(m.rom_write(DATA.ofs(), std::array{data, type}) == E_OK);
                Word msg = NIL;
                for (std::size_t i = operands.size(); i-- > 0;)
                    msg = m.reserve(Quad{PAIR_T, operands[i], msg, UNDEF}).value();
                test::send(m, test::make_actor(m, Word::rom(ROM_BASE_OFS), msg), msg);
            },
            steps + 1);
        INFO("operands from " << static_cast<int>(from));
        if (p.difference) FAIL(*p.difference);
        if (native && from == From::message) CHECK(p.jit->m.native_instructions() == steps);
    }
}

constexpr Num MAX = (Num{1} << 62) - 1;
constexpr Num MIN = -(Num{1} << 62);

// Values that are not fixnums, of all kinds.
const std::vector<Word> OTHERS{UNDEF,
                               NIL,
                               FALSE,
                               TRUE,
                               DATA,
                               FIXNUM_T,
                               device_cap(0),
                               Word::ram(0x0F),
                               Word::rom(ROM_BASE_OFS)};

}  // namespace

TEST_CASE("push, drop and debug in native code", "[jit][instr]") {
    for (const Word w : OTHERS)
        check({{Op::push, w.is_rom() ? w : UNDEF}, {Op::debug, UNDEF}}, {fix(1)});
    check({{Op::push, fix(MAX)}, {Op::push, fix(MIN)}}, {});
    for (const Num n : {0, 1, 3, 4, -1})
        check({{Op::drop, fix(n)}}, {fix(1), fix(2)});
    check({{Op::drop, fix(5)}}, {fix(1), fix(2)}, false);  // more than there are
    check({{Op::drop, UNDEF}}, {fix(1)}, false);
    check({{Op::drop, fix(32)}}, {fix(1)}, false);
}

TEST_CASE("pick, roll and dup in native code", "[jit][instr]") {
    const std::vector<Word> five{fix(1), fix(2), fix(3), fix(4), fix(5)};
    for (Num n = -7; n <= 7; ++n) {
        check({{Op::pick, fix(n)}}, five);
        check({{Op::roll, fix(n)}}, five);
        check({{Op::roll, fix(n)}, {Op::push, fix(9)}, {Op::roll, fix(-n)}}, five);
        check({{Op::pick, fix(n)}, {Op::drop, fix(2)}, {Op::roll, fix(3)}}, five);
        check({{Op::dup, fix(n)}}, five);
    }
    for (const Num n : {8, -8, 9, -9, 31, -32, 32, -33}) {
        check({{Op::pick, fix(n)}}, five, false);
        check({{Op::roll, fix(n)}}, five, false);
        check({{Op::dup, fix(n)}}, five, false);
    }
}

TEST_CASE("eq, typeq and assert in native code", "[jit][instr]") {
    std::vector<Word> values = OTHERS;
    for (const Num n : {Num{0}, Num{1}, Num{-1}, MAX, MIN})
        values.push_back(fix(n));
    for (const Word v : values) {
        for (const Word w : values) {
            if (!w.is_fix() && !w.is_rom()) continue;  // no such constants in ROM
            check({{Op::eq, w}}, {v});
            check({{Op::assert_, w}}, {v}, v == w);
        }
        for (const Word t : {TYPE_T, FIXNUM_T, SPONSOR_T, ACTOR_T, PROXY_T, STUB_T, INSTR_T, PAIR_T,
                             DICT_T, FWD_REF_T, FREE_T, Word::rom(0x101)}) {
            check({{Op::typeq, t}}, {v});
        }
    }
    check({{Op::typeq, UNDEF}}, {fix(1)}, false);
    check({{Op::typeq, fix(1)}}, {fix(1)}, false);
}

TEST_CASE("cmp in native code", "[jit][instr]") {
    const std::array<Num, 7> edges{0, 1, -1, 5000, -5000, MAX, MIN};
    for (Num op = 0; op <= 5; ++op) {
        for (const Num v : edges) {
            for (const Num w : edges)
                check({{Op::cmp, fix(op)}}, {fix(w), fix(v)});
        }
        for (const Word v : OTHERS) {
            const bool identity = op == 0 || op == 5;
            check({{Op::cmp, fix(op)}}, {v, fix(1)}, identity);
            check({{Op::cmp, fix(op)}}, {fix(1), v}, identity);
            check({{Op::cmp, fix(op)}}, {v, v}, identity);
        }
    }
    check({{Op::cmp, fix(6)}}, {fix(1), fix(2)}, false);
}

TEST_CASE("alu in native code", "[jit][instr]") {
    const std::array<Num, 11> edges{0, 1, -1, 7, -7, 4095, 4096, MAX, MIN, MAX - 1, MIN + 1};
    for (Num op = 1; op <= 6; ++op) {  // and, or, xor, add, sub, mul
        for (const Num v : edges) {
            for (const Num w : edges)
                check({{Op::alu, fix(op)}}, {fix(w), fix(v)});
        }
    }
    for (const Num v : edges)
        check({{Op::alu, fix(0)}}, {fix(v)});
    for (Num op = 0; op <= 13; ++op) {
        for (const Word v : OTHERS) {
            check({{Op::alu, fix(op)}}, {v, fix(3)}, false);
            check({{Op::alu, fix(op)}}, {fix(3), v}, false);
        }
    }
}

TEST_CASE("alu div in native code", "[jit][instr]") {
    const std::array<Num, 11> edges{0, 1, -1, 2, -2, 7, -7, MAX, MIN, MAX - 1, MIN + 1};
    for (const Num v : edges) {
        for (const Num w : edges)
            check({{Op::alu, fix(static_cast<Num>(AluOp::div))}}, {fix(w), fix(v)}, w != 0);
    }
}

TEST_CASE("shifts in native code", "[jit][instr]") {
    for (const AluOp op : {AluOp::lsl, AluOp::lsr, AluOp::asr, AluOp::rol, AluOp::ror}) {
        const bool rotates = op == AluOp::rol || op == AluOp::ror;
        for (const Num v : {Num{0}, Num{1}, Num{-1}, Num{0x1234567}, MAX, MIN}) {
            for (const Num k : {Num{0}, Num{1}, Num{31}, Num{61}, Num{62}, Num{63}, Num{64},
                                Num{-1}, Num{-62}, Num{-63}, Num{-64}, MAX, MIN}) {
                check({{Op::alu, fix(static_cast<Num>(op))}}, {fix(k), fix(v)},
                      !rotates && k >= 0 && k <= 62);
            }
        }
    }
}

TEST_CASE("if in native code", "[jit][instr]") {
    std::vector<Word> values = OTHERS;
    for (const Num n : {Num{0}, Num{1}, Num{-1}, MAX, MIN})
        values.push_back(fix(n));
    for (const Word v : values) {
        // Both branches go on in the unit, and leave different stacks.
        QuadBuilder b;
        b.op(Op::msg, fix(1)).op(Op::if_, "yes").push(fix(10)).push(fix(11)).end_commit();
        b.label("yes").push(fix(20)).end_commit();
        for (const std::int64_t limit : {3, 4, 5}) {
            Config c;
            c.ram_init = 256;
            c.jit_threshold = 1;
            c.jit_checked = true;
            const test::Pair p = test::run_both(
                c,
                [&](Machine& m) {
                    b.load(m);
                    const Word msg = m.reserve(Quad{PAIR_T, v, NIL, UNDEF}).value();
                    test::send(m, test::make_actor(m, Word::rom(ROM_BASE_OFS)), msg);
                },
                limit);
            if (p.difference) FAIL(*p.difference);
        }
    }
}

TEST_CASE("nth, msg and state in native code", "[jit][instr]") {
    const std::vector<Word> three{fix(1), DATA, fix(3)};
    for (Num n = -5; n <= 5; ++n) {
        check({{Op::msg, fix(n)}}, three);
        check({{Op::state, fix(n)}}, three);
        check({{Op::msg, fix(0)}, {Op::nth, fix(n)}}, three);
        for (const Word v : OTHERS)
            check({{Op::nth, fix(n)}}, {v});
        check({{Op::nth, fix(n)}}, {fix(5)});
    }
    check({{Op::msg, fix(32)}}, three, false);
}

TEST_CASE("pair and part in native code", "[jit][instr]") {
    const std::vector<Word> four{fix(1), DATA, fix(3), NIL};
    for (Num n = -1; n <= 5; ++n) {
        check({{Op::pair, fix(n)}}, four);
        check({{Op::pair, fix(n)}, {Op::part, fix(n)}}, four);
        check({{Op::msg, fix(0)}, {Op::part, fix(n)}}, four, n <= 4);
    }
    check({{Op::pair, fix(7)}}, four, false);
    for (const Word v : OTHERS)
        check({{Op::part, fix(1)}}, {v}, false);
}

TEST_CASE("quad in native code", "[jit][instr]") {
    // Types that are known in the unit.
    for (const Word t : {PAIR_T, DICT_T, Word::rom(0x101)}) {
        for (Num n = 1; n <= 5; ++n) {
            const bool fits = n == (t == PAIR_T ? 3 : 4);
            check({{Op::push, t}, {Op::quad, fix(n)}}, {fix(1), fix(2), fix(3)}, fits);
        }
        check({{Op::push, t}, {Op::quad, fix(t == PAIR_T ? 3 : 4)}, {Op::quad, fix(-4)}},
              {fix(1), fix(2), fix(3)});
    }
    for (const Word t : {FIXNUM_T, TYPE_T, ACTOR_T, INSTR_T, STUB_T, UNDEF, fix(1)}) {
        for (Num n = 1; n <= 4; ++n)
            check({{Op::push, t}, {Op::quad, fix(n)}}, {fix(1), fix(2), fix(3)}, false);
    }
    // Types that are not.
    check({{Op::quad, fix(3)}}, {PAIR_T, fix(1), fix(2)}, false);
    for (const Word v : OTHERS) {
        for (Num n = -5; n <= 0; ++n)
            check({{Op::quad, fix(n)}}, {v}, false);
    }
    check({{Op::quad, fix(-4)}}, {DATA});
    check({{Op::quad, fix(-1)}}, {DATA});
}

TEST_CASE("a deep stack does not fit into registers", "[jit][instr]") {
    std::vector<Step> code;
    std::vector<Word> operands;
    for (Num i = 0; i < 20; ++i) {
        operands.push_back(fix(i));
        code.push_back({Op::push, fix(100)});
        code.push_back({Op::alu, fix(static_cast<Num>(AluOp::add))});
        code.push_back({Op::roll, fix(-20)});
    }
    for (Num i = 0; i < 10; ++i)
        code.push_back({Op::pick, fix(3 * i + 1)});
    code.push_back({Op::pair, fix(14)});
    check(code, operands);
}

TEST_CASE("jump in native code", "[jit][instr]") {
    for (const Word v : OTHERS)
        check({{Op::jump, UNDEF}}, {v}, false);
    check({{Op::jump, UNDEF}}, {fix(3)}, false);
}
