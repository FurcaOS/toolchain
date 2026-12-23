#include <catch2/catch_test_macros.hpp>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

bool is_free(const Machine& m, Word p) {
    return m.ram()[p.ofs()][T] == FREE_T;
}

}  // namespace

TEST_CASE("an unreachable actor is collected", "[core][gc]") {
    Machine m;
    const Word lost = Machine::cap_to_ptr(test::make_actor(m, Word::rom(16), fix(1)));
    const Word state = test::list(m, {fix(1), fix(2)});
    const Word kept_cap = test::make_actor(m, Word::rom(16), state);
    const Word ep = test::send(m, kept_cap, NIL);
    m.gc_collect();
    CHECK(is_free(m, lost));
    CHECK_FALSE(is_free(m, Machine::cap_to_ptr(kept_cap)));  // the event's target
    CHECK_FALSE(is_free(m, ep));                             // in the event queue
    CHECK_FALSE(is_free(m, state));                          // the target's state
    CHECK(m.free_count() == 1);
    CHECK(m.gc_count() == 1);
    // The free list is usable.
    CHECK(m.reserve(Quad{PAIR_T, NIL, NIL, UNDEF}) == lost);
}

TEST_CASE("the stub chain and waiting events are roots", "[core][gc]") {
    Machine m;
    const Word target = test::make_actor(m, Word::rom(16));
    const Word stub = m.reserve(Quad{STUB_T, device_cap(0), target, NIL}).value();
    m.set_z(MEMORY, stub);  // link into the root chain
    const Word other = test::make_actor(m, Word::rom(16));
    const Word ep = m.reserve(Quad{SPONSOR, other, NIL, NIL}).value();
    m.z_queue_put(SPONSOR, ep);  // waiting on the root sponsor
    m.gc_collect();
    CHECK(m.free_count() == 0);
}

TEST_CASE("collection happens between transactions, below the free share", "[core][gc]") {
    Machine m;
    QuadBuilder b;
    // Each event creates an actor that nobody keeps.
    b.label("beh").push(NIL).push("beh").op(Op::actor, ActorOp::create).end_commit();
    b.load(m);
    const Word a = test::make_actor(m, b.at("beh"));
    for (int i = 0; i < 50; ++i)
        test::send(m, a, NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(m.gc_count() > 1);  // at least one before the final collection
}

TEST_CASE("RAM grows inside an instruction and is never collected there", "[core][gc]") {
    Config c;
    c.ram_init = 32;
    c.move_ram_on_alloc = true;  // every allocation moves RAM: ASan finds stale references
    Machine m{c};
    QuadBuilder b;
    b.label("beh");
    for (int i = 0; i < 20; ++i)
        b.push(fix(i));
    b.op(Op::pair, fix(19)).op(Op::state, fix(0)).op(Op::pair, fix(1));
    b.push("beh").op(Op::actor, ActorOp::become).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("beh")), NIL);
    CHECK(m.run_loop(20) == UNDEF);  // stopped mid-transaction, after 19 pushes
    CHECK(m.k_first().is_ram());
    CHECK(m.gc_count() == 0);
    CHECK(m.ram_size() > 32);  // grew
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(m.gc_count() >= 1);
}

TEST_CASE("RAM full gives E_NO_MEM to the root sponsor", "[core][gc]") {
    Config c;
    c.ram_init = 64;
    c.ram_max = 256;
    Machine m{c};
    QuadBuilder b;
    b.label("loop").push(fix(1)).op_to(Op::debug, UNDEF, "loop");  // the stack grows forever
    b.load(m);
    test::send(m, test::make_actor(m, b.at("loop")), NIL);
    CHECK(m.run_loop(0) == fix(E_NO_MEM));
}

TEST_CASE("a long transaction is collected between its instructions", "[core][gc]") {
    Config c;
    c.ram_init = 64;
    c.ram_max = 256;
    Machine m{c};
    QuadBuilder b;
    b.label("loop").push(fix(1)).op_to(Op::drop, fix(1),
                                       "loop");  // a stack pair of garbage per round
    b.load(m);
    test::send(m, test::make_actor(m, b.at("loop")), NIL);
    CHECK(m.run_loop(100000) == UNDEF);  // stopped by the limit, not by E_NO_MEM
    CHECK(m.k_first().is_ram());         // still inside the one transaction
    CHECK(m.gc_count() >= 1);
    CHECK(m.ram_size() <= c.ram_max);
}

TEST_CASE("a large live heap near the maximum is not marked at every check", "[core][gc]") {
    Config c;
    c.ram_max = 65536;
    Machine m{c};
    QuadBuilder b;
    // A list as garbage in every round.
    b.label("loop").push(NIL).push(fix(1)).op(Op::pair, fix(1)).op_to(Op::drop, fix(1), "loop");
    b.load(m);
    // 60000 live quads leave less than an eighth free, however often it collects.
    Word live = NIL;
    for (int i = 0; i < 60000; ++i)
        live = m.reserve(Quad{PAIR_T, fix(i), live, UNDEF}).value();
    test::send(m, test::make_actor(m, b.at("loop"), live), NIL);
    const std::int64_t steps = 100000;
    CHECK(m.run_loop(steps) == UNDEF);  // stopped by the limit, not by E_NO_MEM
    CHECK(m.gc_count() >= 1);
    // Each collection waits until half of what the last one left is used.
    CHECK(m.gc_count() < steps / Machine::GC_CHECK_STEPS / 4);
}

TEST_CASE("a ROM pointer in an actor's behavior marks its range", "[core][gc][unload]") {
    Machine m;
    m.set_rom_ranges({RomRange{.base = 0x100, .quads = 0x10, .id = 7},
                      RomRange{.base = 0x200, .quads = 0x10, .id = 8},
                      RomRange{.base = 0x300, .quads = 0x10, .id = 9}});
    const Word a = test::make_actor(m, Word::rom(0x20f));  // last quad of 0x200
    test::send(m, a, NIL);
    const Word lost = test::make_actor(m, Word::rom(0x300));  // nobody keeps it
    (void)lost;
    m.gc_collect();
    CHECK(m.rom_marks() == std::vector<std::uint8_t>{0, 1, 0});
    // Marks are found anew by each collection.
    m.set_rom_ranges({RomRange{.base = 0x210, .quads = 0x10, .id = 1}});
    m.gc_collect();
    CHECK(m.rom_marks() == std::vector<std::uint8_t>{0});  // 0x20f is outside
}
