// When the machine compiles and runs native code, and what it does around it.
#include <catch2/catch_test_macros.hpp>

#include <array>
#include <bit>
#include <vector>

#include "support/differential.hpp"
#include "support/quad_builder.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/devices/timer.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

Config small() {
    Config c;
    c.ram_init = 4096;
    c.jit_threshold = 1;
    c.jit_checked = true;
    c.jit_code_limit = 1 << 18;
    return c;
}

// Adds up the numbers from `rounds` to 1, with a list as garbage in every
// round, and commits.
QuadBuilder loop(Num rounds) {
    QuadBuilder b;
    b.label("beh").push(fix(0)).push(fix(rounds));
    b.label("loop")            // ( sum n )
        .op(Op::pick, fix(1))  // sum n n
        .op(Op::if_, "more")   // sum n
        .end_commit();
    b.label("more")
        .op(Op::roll, fix(2))     // n sum
        .op(Op::pick, fix(2))     // n sum n
        .op(Op::alu, AluOp::add)  // n sum'
        .push(NIL)
        .op(Op::pick, fix(2))
        .op(Op::pair, fix(1))  // n sum' (sum')
        .op(Op::drop, fix(1))
        .op(Op::roll, fix(2))  // sum' n
        .push(fix(1))
        .op(Op::alu, AluOp::sub)
        .push("loop")
        .op(Op::jump);
    return b;
}

void start(Machine& m, const QuadBuilder& b, int actors = 1) {
    b.load(m);
    for (int i = 0; i < actors; ++i)
        test::send(m, test::make_actor(m, b.at("beh")), NIL);
}

void same(const Config& c, const QuadBuilder& b, std::int64_t limit, std::int64_t slice = 0,
          int actors = 1) {
    const test::Pair p = test::run_both(c, [&](Machine& m) { start(m, b, actors); }, limit, slice);
    INFO("limit " << limit << ", slice " << slice);
    if (p.difference) FAIL(*p.difference);
}

std::unique_ptr<Machine> machine(Config c) {
    c.jit = Jit::on;
    auto m = std::make_unique<Machine>(c);
    if (m->native_compiler() == nullptr) m->set_native_compiler(test::demand_compiler(c));
    return m;
}

}  // namespace

TEST_CASE("a hot loop runs as native code, cold code does not", "[jit][machine]") {
    Config c = small();
    c.jit_threshold = 64;
    auto m = machine(c);
    start(*m, loop(100000));
    CHECK(m->run_loop(0) == fix(E_OK));
    CHECK(m->instructions() == 2 + 100000 * 14 + 3);
    CHECK(m->native_instructions() > m->instructions() * 9 / 10);

    auto cold = machine(c);
    start(*cold, loop(1));
    CHECK(cold->run_loop(0) == fix(E_OK));
    CHECK(cold->native_instructions() == 0);
    CHECK(cold->native_compiler()->units() == 0);
}

TEST_CASE("a step limit may fall on each instruction", "[jit][machine]") {
    for (std::int64_t slice = 1; slice <= 45; ++slice)
        same(small(), loop(20), 400, slice);
    for (std::int64_t limit = 1; limit <= 60; ++limit)
        same(small(), loop(1000), limit);
    auto m = machine(small());
    start(*m, loop(1000000));
    CHECK(m->run_loop(100001) == UNDEF);
    CHECK(m->last_steps() == 100001);
    CHECK(m->instructions() == 100000);  // the first step dispatched the event
}

TEST_CASE("a quota may run out at each instruction", "[jit][machine]") {
    Config c = small();
    c.refill = Refill::never;
    for (std::int64_t quota = 0; quota <= 60; ++quota) {
        c.quota_cycles = quota;
        c.quota_memory = 1000;
        same(c, loop(1000), 2000);
        c.quota_cycles = 1000;
        c.quota_memory = quota;
        same(c, loop(1000), 2000);
    }
    c.quota_cycles = 100000;
    c.quota_memory = 100000;
    same(c, loop(1000000), 1000000);
}

TEST_CASE("native code charges for values that it never stores", "[jit][machine]") {
    QuadBuilder b;
    b.label("beh").push(fix(1)).op(Op::drop, fix(1)).end_commit();
    auto m = machine(small());
    start(*m, b);
    (void)m->run_loop(1);
    const Num memory = m->sponsor_memory(SPONSOR).fix();
    const Raw top = m->ram_top();
    REQUIRE(m->run_native(2, false) == 2);
    CHECK(m->sponsor_memory(SPONSOR).fix() == memory - 1);
    CHECK(m->ram_top() == top);
}

TEST_CASE("errors in native code are those of the interpreter", "[jit][machine]") {
    const auto run = [](const QuadBuilder& code) {
        const test::Pair p = test::run_both(small(), [&](Machine& m) { start(m, code); }, 100000);
        if (p.difference) FAIL(*p.difference);
        CHECK(p.jit->m.native_instructions() > 0);
        CHECK_FALSE(p.jit->audits.str().empty());
        return p.jit->audits.str();
    };
    QuadBuilder assertion;  // fails in round 100
    assertion.label("beh").push(fix(100));
    assertion.label("loop").push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1));
    assertion.push(fix(0)).op(Op::cmp, CmpOp::gt).op(Op::assert_, TRUE).push("loop").op(Op::jump);
    CHECK(run(assertion).starts_with(std::to_string(E_ASSERT)));
    QuadBuilder jump;
    jump.label("beh").push(fix(3)).push(fix(4)).op(Op::actor, ActorOp::self);
    jump.op(Op::drop, fix(1)).op(Op::jump);  // to 4, which another unit left
    CHECK(run(jump).starts_with(std::to_string(E_NOT_EXE)));
}

TEST_CASE("actors that compute at the same time alternate", "[jit][machine]") {
    same(small(), loop(200), 100000, 0, 2);
    same(small(), loop(200), 100000, 777, 3);
}

TEST_CASE("the interpreter does what others want to watch", "[jit][machine]") {
    Config c = small();
    auto traced = machine(c);
    int lines = 0;
    traced->set_trace_fn([&](Word, Word) { ++lines; });
    start(*traced, loop(100));
    CHECK(traced->run_loop(0) == fix(E_OK));
    CHECK(traced->native_instructions() == 0);
    CHECK(lines == traced->instructions());

    c.decoded_cache = false;
    c.jit = Jit::on;
    Machine plain{c};
    plain.set_native_compiler(test::demand_compiler(c));
    start(plain, loop(100));
    CHECK(plain.run_loop(0) == fix(E_OK));
    CHECK(plain.native_instructions() == 0);
}

TEST_CASE("code loaded at the same place replaces the native code", "[jit][machine]") {
    auto m = machine(small());
    const auto answer = [&](Num n) {
        QuadBuilder b;
        b.label("beh").push(fix(n)).op(Op::push, fix(0)).op(Op::drop, fix(1)).end_commit();
        start(*m, b);
        (void)m->run_loop(4);  // before the end of the transaction
        const Num top = test::stack(*m).at(0).fix();
        (void)m->run_loop(0);
        return top;
    };
    CHECK(answer(1) == 1);
    CHECK(m->native_instructions() > 0);
    CHECK(answer(2) == 2);
    m->rom_clear(ROM_BASE_OFS, 4);
    CHECK(answer(3) == 3);
}

TEST_CASE("full code memory is emptied", "[jit][machine]") {
    // Many loops one after the other, in room for a few units.
    QuadBuilder b;
    b.label("beh");
    for (int i = 0; i < 200; ++i) {
        const std::string loop = "loop" + std::to_string(i);
        const std::string done = "done" + std::to_string(i);
        b.push(fix(10));
        b.label(loop).push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1));
        b.push(fix(0)).op(Op::cmp, CmpOp::eq).op(Op::if_, done.c_str());
        b.push(loop.c_str()).op(Op::jump);
        b.label(done).op(Op::drop, fix(1));
    }
    b.end_commit();
    Config c = small();
    c.jit_code_limit = 1;  // one page
    same(c, b, 100000);
    auto m = machine(c);
    start(*m, b);
    CHECK(m->run_loop(0) == fix(E_OK));
    CHECK(m->native_compiler()->code_bytes() > 2 * 16384);
    CHECK(m->native_instructions() > m->instructions() / 2);
}

TEST_CASE("a unit that gets too large is compiled in pieces", "[jit][machine]") {
    // Each round copies the stack and leaves it in two versions, so that the
    // code of all paths together exceeds the limit of a unit (found by
    // jit_fuzz).
    QuadBuilder b;
    b.label("beh");
    for (int i = 0; i < 31; ++i)
        b.op(Op::msg, fix(0));
    b.op(Op::actor, ActorOp::self).op(Op::drop, fix(1));
    for (int i = 0; i < 25; ++i)
        b.op(Op::dup, fix(31)).op(Op::msg, fix(1)).op(Op::if_, "out");
    b.label("out").op(Op::nth, fix(1)).end_commit();
    same(small(), b, 1000);
    auto m = machine(small());
    start(*m, b);
    CHECK(m->run_loop(0) == fix(E_OK));
    CHECK(m->native_instructions() > m->instructions() * 3 / 4);
}

TEST_CASE("an instruction that native code never handles is left out", "[jit][machine]") {
    // `part` of a list that is too short gives #?, which native code leaves
    // to the interpreter.
    QuadBuilder b;
    b.label("beh").push(fix(2000));
    b.label("loop").push(NIL).op(Op::part, fix(1)).op(Op::drop, fix(2));
    b.push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1)).op(Op::if_, "more").end_commit();
    b.label("more").push("loop").op(Op::jump);
    same(small(), b, 100000);
    auto m = machine(small());
    start(*m, b);
    CHECK(m->run_loop(0) == fix(E_OK));
    // In the end only `part` is interpreted, one instruction of nine.
    CHECK(m->native_compiler()->units() < 20);
    CHECK(m->native_instructions() > m->instructions() * 3 / 4);
}

TEST_CASE("garbage of native code is collected at its boundaries", "[jit][machine][gc]") {
    Config c = small();
    c.ram_init = 256;
    c.ram_max = 4096;
    auto m = machine(c);
    start(*m, loop(1000000));
    CHECK(m->run_loop(1000000) == UNDEF);
    CHECK(m->k_first().is_ram());
    CHECK(m->gc_count() > 10);
    CHECK(m->native_instructions() > 900000);
    // Rounds 1000000 down: the sum is still right after all collections.
    const auto stack = test::stack(*m);
    const Num rounds = (1000000 - 3) / 14;
    CHECK(stack.at(stack.size() - 1).fix() >= rounds);
}

TEST_CASE("RAM moves while native code allocates", "[jit][machine][gc]") {
    Config c = small();
    c.ram_init = 32;
    c.move_ram_on_alloc = true;
    same(c, loop(50), 2000);
}

TEST_CASE("a timer fires during a computation at the same step", "[jit][machine]") {
    Config c = small();
    c.deterministic = true;  // 1 µs per instruction
    const QuadBuilder b = loop(1000);
    const auto setup = [&](Machine& m) {
        m.install_device(devices::TIMER_KEY, std::make_unique<devices::TimerDevice>());
        start(m, b);
        for (Num ms = 1; ms <= 9; ms += 2) {
            const Word request = test::list(m, {fix(ms), device_cap(0)}, fix(ms));
            test::send(m, device_cap(devices::TIMER_KEY), request);
        }
    };
    // The slices show between which steps the debug device prints.
    for (const std::int64_t slice : {1, 100, 256, 1000}) {
        const test::Pair p = test::run_both(c, setup, 20000, slice);
        INFO("slice " << slice);
        if (p.difference) FAIL(*p.difference);
        CHECK_FALSE(p.jit->out.str().empty());
        if (slice > 1) CHECK(p.jit->m.native_instructions() > 5000);
    }
}

// Words that no correct stack or free list links to. The first is a fixnum
// that has the tag bit of a RAM pointer.
std::vector<Word> bad_links() {
    return {fix(-(Num{1} << 61)),         fix(-1),       fix(3),
            Word::ram(Raw{1} << 40),      SPONSOR,       MEMORY,
            Machine::ptr_to_cap(SPONSOR), Word::rom(20), UNDEF};
}

// A program may be able to forge a sponsor and change quads through it, so
// native code must not trust what it finds in RAM.
TEST_CASE("a broken stack link does not lead out of RAM", "[jit][machine][safety]") {
    for (const Word bad : bad_links()) {
        for (int depth = 0; depth < 2; ++depth) {
            const auto setup = [&](Machine& m) {
                start(m, loop(1000));
                (void)m.run_loop(1 + 2 + 14 * 3);  // at `loop`, with ( sum n )
                if (depth == 0) {
                    m.set_sp(bad);
                } else {
                    m.set_y(m.sp(), bad);
                }
            };
            const test::Pair p = test::run_both(small(), setup, 2000, 50);
            INFO("link " << std::hex << bad.raw << " at depth " << depth);
            if (p.difference) FAIL(*p.difference);
        }
    }
}

TEST_CASE("a broken free list does not lead out of RAM", "[jit][machine][safety]") {
    std::vector<Word> links = bad_links();
    links.push_back(NIL);
    for (const Word bad : links) {
        for (int length = 0; length < 4; ++length) {
            for (const bool cycle : {false, true}) {
                const auto setup = [&](Machine& m) {
                    start(m, loop(1000));
                    (void)m.run_loop(1 + 2 + 14 * 3);
                    // `length` good quads, then the bad link or the first again.
                    Word list = bad;
                    std::vector<Word> quads;
                    for (int i = 0; i < length; ++i) {
                        quads.push_back(*m.reserve(Quad{UNDEF, UNDEF, UNDEF, UNDEF}));
                        m.put(quads.back(), Quad{FREE_T, UNDEF, UNDEF, list});
                        list = quads.back();
                    }
                    if (cycle && length > 0) m.set_z(quads.front(), quads.back());
                    m.set_x(MEMORY, list);
                    m.set_y(MEMORY, fix(1000));
                };
                const test::Pair p = test::run_both(small(), setup, 2000, 50);
                INFO("link " << std::hex << bad.raw << " after " << length << ", cycle " << cycle);
                if (p.difference) FAIL(*p.difference);
            }
        }
    }
}

TEST_CASE("native code preserves the registers of its caller", "[jit][machine]") {
    static Machine* running = nullptr;
    static std::int64_t executed = 0;
    auto m = machine(small());
    const QuadBuilder b = loop(1000);
    start(*m, b);
    (void)m->run_loop(1000);  // everything is compiled
    while (m->ip() != b.at("loop"))
        (void)m->run_loop(1);
    running = m.get();
    void (*call)() = [] { executed = running->run_native(5000, false); };
    std::array<std::uint64_t, 10> after{};
    register auto x0 __asm__("x0") = std::bit_cast<std::uint64_t>(call);
    register auto x1 __asm__("x1") = std::bit_cast<std::uint64_t>(after.data());
    // A call may change x18 on Linux; Apple reserves the register.
#ifdef __APPLE__
#define UFORK_TEST_X18
#else
#define UFORK_TEST_X18 "x18",
#endif
    __asm__ volatile(
        "mov x19, #119\n mov x20, #120\n mov x21, #121\n mov x22, #122\n mov x23, #123\n"
        "mov x24, #124\n mov x25, #125\n mov x26, #126\n mov x27, #127\n mov x28, #128\n"
        "str x1, [sp, #-16]!\n"
        "blr x0\n"
        "ldr x9, [sp], #16\n"
        "stp x19, x20, [x9]\n stp x21, x22, [x9, #16]\n stp x23, x24, [x9, #32]\n"
        "stp x25, x26, [x9, #48]\n stp x27, x28, [x9, #64]\n"
        : "+r"(x0), "+r"(x1)
        :
        : UFORK_TEST_X18 "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13",
          "x14", "x15", "x16", "x17", "x19", "x20", "x21", "x22", "x23", "x24", "x25", "x26", "x27",
          "x28", "x30", "cc", "memory", "v0", "v1", "v2", "v3", "v4", "v5", "v6", "v7", "v16",
          "v17", "v18", "v19", "v20", "v21", "v22", "v23", "v24", "v25", "v26", "v27", "v28", "v29",
          "v30", "v31");
#undef UFORK_TEST_X18
    CHECK(executed > 4900);
    for (std::uint64_t i = 0; i < 10; ++i)
        CHECK(after[i] == 119 + i);
}
