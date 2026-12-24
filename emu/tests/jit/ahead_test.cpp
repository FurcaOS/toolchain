// Handlers that run ahead of their turns (emulator design §7.6): whatever
// they do ahead must take effect, be charged and be counted at the same step
// as with the interpreter.
#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <deque>
#include <vector>

#include "support/jit_programs.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/devices/timer.hpp"

using namespace ufork;
using test::loop;
using test::machine;
using test::QuadBuilder;
using test::same;
using test::small;
using test::start;

namespace {

// A sponsor made by hand, with a controller that gets the sponsor as its
// message when a quota runs out.
Word make_sponsor(Machine& m, Word controller, Num memory, Num events, Num cycles) {
    const Word quota = m.reserve(Quad{fix(memory), fix(events), fix(cycles), UNDEF}).value();
    const Word sponsor = m.reserve(Quad{SPONSOR_T, quota, UNDEF, NIL}).value();
    m.set_sponsor_signal(sponsor, m.reserve(Quad{SPONSOR, controller, sponsor, NIL}).value());
    return sponsor;
}

void send_from(Machine& m, Word sponsor, Word target, Word msg) {
    m.event_enqueue(m.reserve(Quad{sponsor, target, msg, NIL}).value());
}

// Compares both ways, in one run and in slices.
template <typename Setup>
void same_runs(const Config& c, Setup&& setup, std::int64_t limit,
               std::initializer_list<std::int64_t> slices = {0, 1, 7, 100}) {
    for (const std::int64_t slice : slices) {
        const test::Pair p =
            test::run_both(c, setup, slice == 1 ? std::min<Num>(limit, 1500) : limit, slice);
        INFO("slice " << slice);
        if (p.difference) FAIL(*p.difference);
    }
}

// Counts `rounds` down and then does what `end` adds, with an empty stack.
template <typename End>
QuadBuilder delay(Num rounds, End&& end) {
    QuadBuilder b;
    b.label("wait").push(fix(rounds));
    b.label("again").push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1));
    b.op(Op::if_, "on").op(Op::drop, fix(1));
    end(b);
    b.label("on").push("again").op(Op::jump);
    return b;
}

}  // namespace

TEST_CASE("the queue of leads keeps its order", "[jit][ahead]") {
    // Against a deque, with more entries than the ring has at first, from
    // each position of its head.
    for (int turns = 0; turns < 9; ++turns) {
        LeadQueue ring;
        std::deque<Num> model;
        Num next = 0;
        const auto push = [&] {
            Lead lead;
            lead.kp = fix(next);
            ring.push_back(lead);
            model.push_back(next++);
        };
        const auto check = [&] {
            REQUIRE(ring.size() == model.size());
            for (std::size_t i = 0; i < model.size(); ++i)
                REQUIRE(ring[i].kp == fix(model[i]));
        };
        const auto rotate = [&] {
            ring.rotate();
            model.push_back(model.front());
            model.pop_front();
        };
        for (int i = 0; i < 5; ++i)
            push();
        for (int i = 0; i < turns; ++i) {
            ring.pop_front();
            model.pop_front();
            push();
            check();
        }
        for (int i = 0; i < 40; ++i) {
            push();
            rotate();
            check();
        }
        while (!model.empty()) {
            rotate();
            ring.pop_front();
            model.pop_front();
            check();
        }
    }
}

TEST_CASE("each instruction is charged at its turn what the interpreter charges", "[jit][ahead]") {
    // One step at a time, so that the quota is compared after each turn.
    QuadBuilder b;
    b.label("beh").push(fix(20));
    b.label("loop");
    b.push(fix(7)).push(fix(3)).op(Op::alu, AluOp::div);
    b.op(Op::alu, AluOp::mul).op(Op::dup, fix(1)).op(Op::cmp, CmpOp::lt);
    b.op(Op::eq, TRUE).op(Op::typeq, FIXNUM_T).op(Op::drop, fix(1));
    b.push(fix(1)).push(fix(2)).push(NIL).op(Op::dup, fix(3));
    b.op(Op::pair, fix(2)).op(Op::pick, fix(1)).op(Op::part, fix(2));
    b.op(Op::roll, fix(-3)).op(Op::roll, fix(2)).op(Op::pick, fix(-2));
    b.op(Op::drop, fix(4)).op(Op::nth, fix(1)).op(Op::drop, fix(4));
    b.push(fix(5)).push(fix(6)).push(PAIR_T).op(Op::quad, fix(3));
    b.op(Op::quad, fix(-3)).op(Op::drop, fix(3));
    b.op(Op::msg, fix(0)).op(Op::msg, fix(1)).op(Op::state, fix(0)).op(Op::drop, fix(3));
    b.push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1)).op(Op::if_, "on").end_commit();
    b.label("on").push("loop").op(Op::jump);
    for (const int actors : {2, 3}) {
        const test::Pair p =
            test::run_both(small(), [&](Machine& m) { start(m, b, actors); }, 20000, 1);
        if (p.difference) FAIL(*p.difference);
        CHECK(p.jit->audits.str().empty());
        CHECK(p.jit->m.last_stop() == Stop::idle);
        CHECK(p.jit->m.native_instructions() > p.jit->m.instructions() / 2);
    }
}

TEST_CASE("computing actors run as native code", "[jit][ahead]") {
    for (const int actors : {2, 3, 8}) {
        auto m = machine(small());
        start(*m, loop(2000), actors);
        CHECK(m->run_loop(0) == fix(E_OK));
        CHECK(m->native_instructions() > m->instructions() * 9 / 10);
        CHECK(m->ahead() == 0);
        same(small(), loop(2000), 1000000, 0, actors);
    }
}

TEST_CASE("a lead of 0 switches running ahead off", "[jit][ahead]") {
    Config c = small();
    c.jit_lead = 0;
    auto m = machine(c);
    start(*m, loop(2000), 2);
    CHECK(m->run_loop(50000) == UNDEF);
    CHECK(m->k_first() != m->k_last());
    CHECK(m->native_instructions() == 0);
    same(c, loop(200), 100000, 0, 2);
}

TEST_CASE("each limit of a lead gives the same results", "[jit][ahead]") {
    for (std::uint32_t lead = 1; lead <= 40; ++lead) {
        Config c = small();
        c.jit_lead = lead;
        same(c, loop(50), 100000, 0, 3);
    }
}

TEST_CASE("a step limit may fall on each turn", "[jit][ahead]") {
    for (const int actors : {2, 3, 9}) {
        for (std::int64_t slice = 1; slice <= 45; ++slice)
            same(small(), loop(20), 600, slice, actors);
        for (std::int64_t limit = 1; limit <= 200; ++limit)
            same(small(), loop(1000), limit, 0, actors);
    }
}

TEST_CASE("counters are exact when handlers are ahead", "[jit][ahead]") {
    auto m = machine(small());
    start(*m, loop(1000), 3);
    CHECK(m->run_loop(1000) == UNDEF);
    CHECK(m->last_steps() == 1000);
    CHECK(m->instructions() == 999);  // the first step dispatched an event
    CHECK(m->ahead() > 0);
    CHECK(m->ahead() == m->ahead(0) + m->ahead(1) + m->ahead(2));
    CHECK(m->ahead(3) == 0);
    CHECK(m->native_instructions() <= m->instructions());
}

TEST_CASE("a shared quota may run out at each turn", "[jit][ahead]") {
    Config c = small();
    c.refill = Refill::never;
    for (const int actors : {2, 3}) {
        for (Num quota = 0; quota <= 200; ++quota) {
            c.quota_cycles = quota;
            c.quota_memory = 100000;
            same(c, loop(1000), 3000, 0, actors);
            c.quota_cycles = 100000;
            c.quota_memory = quota;
            same(c, loop(1000), 3000, 0, actors);
        }
    }
}

TEST_CASE("instructions that charge several quads run out within them", "[jit][ahead]") {
    QuadBuilder b;
    b.label("beh").push(fix(1)).push(fix(2)).push(fix(3));
    b.label("loop").op(Op::dup, fix(3)).push(NIL).op(Op::pair, fix(3)).op(Op::part, fix(2));
    b.op(Op::drop, fix(3)).push("loop").op(Op::jump);
    Config c = small();
    c.refill = Refill::never;
    for (Num quota = 0; quota <= 120; ++quota) {
        c.quota_memory = quota;
        same(c, b, 2000, 0, 3);
    }
}

TEST_CASE("each sponsor pays for its own handlers", "[jit][ahead]") {
    // The controller gives a sponsor that has run out more, and starts it.
    QuadBuilder b = loop(60);
    b.label("refill").op(Op::msg, fix(0));
    b.push(fix(90)).op(Op::sponsor, SponsorOp::cycles);
    b.push(fix(70)).op(Op::sponsor, SponsorOp::memory);
    b.push(fix(3)).op(Op::sponsor, SponsorOp::events);
    b.op(Op::actor, ActorOp::self).op(Op::sponsor, SponsorOp::start).end_commit();
    for (Num cycles = 1; cycles <= 200; cycles += 3) {
        const auto setup = [&](Machine& m) {
            b.load(m);
            for (int i = 0; i < 3; ++i) {
                const Word controller = test::make_actor(m, b.at("refill"));
                const Word s = make_sponsor(m, controller, 60 + 7 * i, 4, cycles + 11 * i);
                send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
                send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
            }
            test::send(m, test::make_actor(m, b.at("beh")), NIL);
        };
        same_runs(small(), setup, 20000, {0, 37});
    }
}

TEST_CASE("a sponsor is stopped or reclaimed while its handler is ahead", "[jit][ahead]") {
    for (const SponsorOp op : {SponsorOp::stop, SponsorOp::reclaim}) {
        for (Num rounds = 1; rounds <= 40; ++rounds) {
            const QuadBuilder b = delay(rounds, [&](QuadBuilder& q) {
                q.op(Op::msg, fix(0)).op(Op::sponsor, op).end_commit();
            });
            QuadBuilder worker{ROM_BASE_OFS + 32};
            worker.label("beh").push(fix(0));
            worker.label("loop").push(fix(1)).op(Op::alu, AluOp::add).push("loop").op(Op::jump);
            QuadBuilder ignore{ROM_BASE_OFS + 48};
            ignore.label("beh").end_commit();
            same_runs(small(),
                      [&](Machine& m) {
                          b.load(m);
                          worker.load(m);
                          ignore.load(m);
                          const Word controller = test::make_actor(m, ignore.at("beh"));
                          const Word s = make_sponsor(m, controller, 100000, 10, 100000);
                          send_from(m, s, test::make_actor(m, worker.at("beh")), NIL);
                          send_from(m, s, test::make_actor(m, worker.at("beh")), NIL);
                          test::send(m, test::make_actor(m, b.at("wait")), s);
                      },
                      5000, {0, 1});
        }
    }
}

TEST_CASE("a sponsor without events suspends handlers that are ahead", "[jit][ahead]") {
    // Two handlers count without using memory; the third event finds no quota
    // for it, which suspends the sponsor although it has cycles left.
    QuadBuilder b;
    b.label("beh").push(fix(5)).push(fix(6)).push(fix(7));
    b.label("loop").op(Op::roll, fix(2)).op(Op::roll, fix(3)).op_to(Op::roll, fix(-2), "loop");
    b.label("ignore").end_commit();
    for (int others = 0; others <= 40; ++others) {
        const auto setup = [&](Machine& m) {
            b.load(m);
            const Word s = make_sponsor(m, test::make_actor(m, b.at("ignore")), 1000, 2, 100000);
            send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
            send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
            for (int i = 0; i < others; ++i)
                test::send(m, test::make_actor(m, b.at("ignore")), NIL);
            send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
        };
        same_runs(small(), setup, 3000, {0, 1});
        const test::Pair p = test::run_both(small(), setup, 3000);
        CHECK(p.plain->m.last_stop() == Stop::idle);
    }
}

TEST_CASE("a quota that another handler reads is exact", "[jit][ahead]") {
    // Reads the three numbers again and again and prints them.
    QuadBuilder b = loop(300);
    b.label("read").push(fix(40));
    b.label("next").op(Op::msg, fix(0)).op(Op::quad, fix(-4)).op(Op::drop, fix(1));
    b.op(Op::roll, fix(-3)).op(Op::drop, fix(2)).op(Op::quad, fix(-3));  // memory events cycles
    for (int i = 0; i < 3; ++i)
        b.op(Op::state, fix(0)).op(Op::actor, ActorOp::send);
    b.push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1)).op(Op::if_, "again").end_commit();
    b.label("again").push("next").op(Op::jump);
    const auto setup = [&](Machine& m) {
        b.load(m);
        const Word s = make_sponsor(m, device_cap(0), 100000, 100, 100000);
        for (int i = 0; i < 3; ++i)
            send_from(m, s, test::make_actor(m, b.at("beh")), NIL);
        test::send(m, test::make_actor(m, b.at("read"), device_cap(0)), s);
    };
    same_runs(small(), setup, 50000);
    const test::Pair p = test::run_both(small(), setup, 50000);
    CHECK(std::ranges::count(p.jit->out.str(), '\n') == 120);
    CHECK(p.jit->m.native_instructions() > p.jit->m.instructions() / 2);
}

TEST_CASE("quads of a program's types are taken apart in native code", "[jit][ahead]") {
    QuadBuilder b;
    b.label("type").quad(TYPE_T, fix(2), UNDEF, UNDEF);
    b.label("beh").push(fix(3000));
    b.label("loop").push(fix(7)).push(fix(8)).push("type").op(Op::quad, fix(3));
    b.op(Op::quad, fix(-3)).op(Op::drop, fix(3));
    b.push(fix(1)).op(Op::alu, AluOp::sub).op(Op::pick, fix(1)).op(Op::if_, "more").end_commit();
    b.label("more").push("loop").op(Op::jump);
    same(small(), b, 100000);
    auto m = machine(small());
    start(*m, b);
    CHECK(m->run_loop(0) == fix(E_OK));
    CHECK(m->native_instructions() > m->instructions() * 95 / 100);
}

TEST_CASE("messages are sent at the turn of their instruction", "[jit][ahead]") {
    // Actors that compute, send to each other and to the debug device, and
    // create new ones, all at the same time.
    QuadBuilder b;
    b.label("beh").op(Op::msg, fix(0)).push(fix(5));
    b.label("mix").push(fix(1)).op(Op::alu, AluOp::sub);  // n k
    b.op(Op::roll, fix(2)).push(fix(3)).op(Op::alu, AluOp::mul).push(fix(1009));
    b.op(Op::alu, AluOp::div).op(Op::drop, fix(1));  // k n'
    b.op(Op::roll, fix(2)).op(Op::pick, fix(1)).op(Op::if_, "mix_on").op(Op::drop, fix(1));
    b.op(Op::pick, fix(1)).op(Op::state, fix(0)).op(Op::actor, ActorOp::send);
    b.op(Op::pick, fix(1)).push(fix(5)).op(Op::cmp, CmpOp::lt).op(Op::if_, "stop");
    for (int i = 0; i < 2; ++i) {
        b.op(Op::pick, fix(1)).push(fix(i)).op(Op::alu, AluOp::sub);
        b.op(Op::state, fix(0)).push("beh").op(Op::actor, ActorOp::create);
        b.op(Op::actor, ActorOp::send);
    }
    b.label("stop").end_commit();
    b.label("mix_on").push("mix").op(Op::jump);
    const auto setup = [&](Machine& m) {
        b.load(m);
        for (const Num n : {10, 500, 77})
            test::send(m, test::make_actor(m, b.at("beh"), device_cap(0)), fix(n));
    };
    same_runs(small(), setup, 20000, {0, 1, 5, 256, 1000});
    const test::Pair p = test::run_both(small(), setup, 20000);
    CHECK(std::ranges::count(p.jit->out.str(), '\n') > 20);
    CHECK(p.jit->m.native_instructions() > p.jit->m.instructions() / 2);
}

TEST_CASE("an error ahead is reported at its turn", "[jit][ahead]") {
    for (Num rounds = 1; rounds <= 60; ++rounds) {
        QuadBuilder b = delay(
            rounds, [](QuadBuilder& q) { q.push(fix(1)).op(Op::assert_, fix(2)).end_commit(); });
        const auto setup = [&](Machine& m) {
            b.load(m);
            for (int i = 0; i < 3; ++i)
                test::send(m, test::make_actor(m, b.at("wait")), NIL);
        };
        same_runs(small(), setup, 3000, {0, 1});
        const test::Pair p = test::run_both(small(), setup, 3000);
        CHECK(p.jit->audits.str().starts_with(std::to_string(E_ASSERT)));
    }
}

TEST_CASE("a timer fires at the same step while handlers are ahead", "[jit][ahead]") {
    Config c = small();
    c.deterministic = true;
    const QuadBuilder b = loop(500);
    same_runs(c,
              [&](Machine& m) {
                  m.install_device(devices::TIMER_KEY, std::make_unique<devices::TimerDevice>());
                  start(m, b, 3);
                  for (Num ms = 1; ms <= 15; ms += 2) {
                      const Word request = test::list(m, {fix(ms), device_cap(0)}, fix(ms));
                      test::send(m, device_cap(devices::TIMER_KEY), request);
                  }
              },
              30000, {0, 1, 100, 256, 1000});
}

TEST_CASE("ROM changes while handlers are ahead", "[jit][ahead]") {
    const QuadBuilder b = loop(300);
    QuadBuilder other{ROM_BASE_OFS + 64};
    other.label("beh").push(fix(1)).end_commit();
    const auto run = [&](Jit jit) {
        Config c = small();
        c.jit = jit;
        std::unique_ptr<Machine> m;
        if (jit == Jit::on) {
            m = machine(c);
        } else {
            m = std::make_unique<Machine>(c);
        }
        start(*m, b, 3);
        for (int i = 0; i < 50; ++i) {
            (void)m->run_loop(101);
            if (jit == Jit::on && i < 40) CHECK(m->ahead() > 0);
            // As when a library is loaded or unloaded: all native code goes.
            if (i % 2 == 0) {
                other.load(*m);
            } else {
                m->rom_clear(ROM_BASE_OFS + 64, 2);
            }
        }
        (void)m->run_loop(0);
        return m;
    };
    const auto a = run(Jit::on);
    const auto z = run(Jit::off);
    CHECK(a->instructions() == z->instructions());
    CHECK(test::compare_ram(*a, *z) == std::nullopt);
}

TEST_CASE("RAM that suffices for the interpreter suffices for leads", "[jit][ahead][gc]") {
    Config c = small();
    c.ram_init = 64;
    const auto suffices = [&](Jit jit, std::uint64_t ram, int actors) {
        c.ram_max = ram;
        c.jit = jit;
        std::unique_ptr<Machine> m;
        if (jit == Jit::on) {
            m = machine(c);
        } else {
            m = std::make_unique<Machine>(c);
        }
        start(*m, loop(400), actors);
        const Signal s = m->run_loop(0);
        CHECK(m->ram_top() <= ram + ram / 8);
        return s == fix(E_OK);
    };
    for (const int actors : {2, 5, 20}) {
        std::uint64_t low = 64;
        std::uint64_t high = 65536;
        while (low + 1 < high) {
            const std::uint64_t mid = (low + high) / 2;
            (suffices(Jit::off, mid, actors) ? high : low) = mid;
        }
        INFO(actors << " actors need " << high << " quads");
        CHECK(suffices(Jit::on, high, actors));
        CHECK(suffices(Jit::on, high + 100, actors));
    }
}

TEST_CASE("quads used ahead leave the others their share of RAM", "[jit][ahead][gc]") {
    Config c = small();
    c.ram_init = 64;
    c.ram_max = 4096;
    c.gc_free_divisor = 0;  // nothing is collected
    // Makes a list that grows, so that quads are really taken.
    QuadBuilder b;
    b.label("beh").push(NIL);
    b.label("loop").push(fix(1)).op(Op::pair, fix(1)).push("loop").op(Op::jump);
    auto m = machine(c);
    start(*m, b, 4);
    CHECK(m->run_loop(40) == UNDEF);
    CHECK(m->ahead() > 50);
    // Who allocates now finds more than ram_max quads in all, but no more
    // than an eighth of it.
    while (m->reserve(Quad{UNDEF, UNDEF, UNDEF, UNDEF})) {
    }
    CHECK(m->ram_top() > c.ram_max);
    CHECK(m->ram_top() <= c.ram_max + c.ram_max / 8);
}

TEST_CASE("a broken continuation queue does not lead out of memory", "[jit][ahead][safety]") {
    // As if a program had written into the queue through a forged sponsor:
    // the leads then do not belong to the continuations any more.
    for (const int actors : {2, 5}) {
        for (int kind = 0; kind < 4; ++kind) {
            Config c = small();
            c.ram_max = 4096;
            auto m = machine(c);
            start(*m, loop(200), actors);
            CHECK(m->run_loop(300) == UNDEF);
            REQUIRE(m->ahead() > 0);
            const Word first = m->k_first();
            if (kind == 0) m->set_z(first, NIL);    // cut off
            if (kind == 1) m->set_z(first, first);  // a cycle
            if (kind == 2) m->set_k_first(m->z(first));
            if (kind == 3) m->set_z(m->k_last(), first);
            for (int i = 0; i < 20; ++i) {
                (void)m->run_loop(500);
                m->rom_clear(ROM_BASE_OFS + 500, 1);
                (void)m->rom_write(ROM_BASE_OFS + 500, std::vector<Quad>{Quad{NIL, NIL, NIL, NIL}});
            }
            SUCCEED();
        }
    }
}

TEST_CASE("garbage is collected while handlers are ahead", "[jit][ahead][gc]") {
    Config c = small();
    c.ram_init = 256;
    c.ram_max = 8192;
    same(c, loop(3000), 200000, 0, 5);
    same(c, loop(3000), 200000, 997, 5);
    c.move_ram_on_alloc = true;
    same(c, loop(50), 5000, 0, 3);
}
