// Runs the same program in a machine with the JIT compiler and in one
// without, and compares everything that a program or its host can observe.
#pragma once

#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "support/jit_defaults.hpp"
#include "support/memory_cache.hpp"
#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"
#include "ufork/devices/debug.hpp"

namespace test {

using namespace ufork;

// The first difference between the graphs of quads that two machines reach
// from given words. Addresses may differ, but must correspond one to one.
class GraphCompare {
public:
    GraphCompare(const Machine& a, const Machine& b) : a_{a}, b_{b} {}

    void root(const std::string& name, Word a, Word b) { add(name, a, b); }
    // Leaves out the instruction and the stack of a continuation of `a`.
    void ahead(Word continuation) { ahead_.insert(continuation.ofs()); }

    [[nodiscard]] std::optional<std::string> difference() {
        while (!difference_ && !todo_.empty()) {
            const auto [path, a, b] = std::move(todo_.back());
            todo_.pop_back();
            const Quad qa = a_.get(a);
            const Quad qb = b_.get(b);
            const bool ahead = a.is_ram() && ahead_.contains(a.ofs());
            for (std::size_t f = ahead ? Y : T; f < 4; ++f)
                add(path.size() < 60 ? path + "." + "TXYZ"[f] : path, qa[f], qb[f]);
        }
        return difference_;
    }

private:
    struct Pair {
        std::string path;
        Word a;
        Word b;
    };
    static Word address(Word w) { return w.is_cap() ? Machine::cap_to_ptr(w) : w; }

    void add(const std::string& path, Word a, Word b) {
        if (difference_) return;
        const bool pointers = !a.is_fix() && !b.is_fix() && a.is_ram() == b.is_ram() &&
                              a.is_cap() == b.is_cap() && (a.is_ram() || a.is_cap());
        if (!pointers) {
            if (a != b) report(path, a, b);
            return;
        }
        const Raw oa = address(a).ofs();
        const Raw ob = address(b).ofs();
        const auto [to_b, new_a] = to_b_.try_emplace(oa, ob);
        const auto [to_a, new_b] = to_a_.try_emplace(ob, oa);
        if (to_b->second != ob || to_a->second != oa) {
            report(path + " (identity)", a, b);
        } else if (new_a && oa != MEMORY.ofs()) {
            todo_.push_back({path, address(a), address(b)});
        }
    }
    void report(const std::string& path, Word a, Word b) {
        std::ostringstream s;
        s << path << ": " << std::hex << a.raw << " and " << b.raw;
        difference_ = s.str();
    }

    const Machine& a_;
    const Machine& b_;
    std::unordered_map<Raw, Raw> to_b_;
    std::unordered_map<Raw, Raw> to_a_;
    std::unordered_set<Raw> ahead_;
    std::vector<Pair> todo_;
    std::optional<std::string> difference_;
};

// Compares the reserved RAM and all that hangs on it: queues, continuations
// with their stacks, sponsors with their quotas and signals, devices. A
// continuation of `a` that is ahead of its turns has another instruction and
// stack; they are compared once it is not.
inline std::optional<std::string> compare_ram(const Machine& a, const Machine& b) {
    GraphCompare g{a, b};
    std::size_t i = 0;
    for (Word kp = a.k_first(); kp.is_ram(); kp = a.z(kp)) {
        if (a.ahead(i++) > 0) g.ahead(kp);
    }
    g.root("ddeque", DDEQUE, DDEQUE);
    g.root("sponsor", SPONSOR, SPONSOR);
    for (std::int64_t key = 0; key < static_cast<std::int64_t>(DEVICE_MAX); ++key)
        g.root("device", device_cap(key), device_cap(key));
    return g.difference();
}

// One of the two machines, with a log of what it lets the host see.
struct Observed {
    std::ostringstream out;
    std::ostringstream audits;
    Machine m;

    explicit Observed(const Config& c) : m{c} {
        m.install_device(0, std::make_unique<devices::DebugDevice>(out));
        m.set_audit_fn([this](const Audit& a) {
            audits << a.error << ' ';
            // An address in RAM means nothing in the other machine.
            const bool ram = !a.reason.is_fix() && !a.reason.is_rom();
            ram ? audits << "ram" : audits << a.reason.raw;
            audits << '\n';
        });
    }
};

struct Pair {
    std::unique_ptr<Observed> jit;
    std::unique_ptr<Observed> plain;
    // The first difference, if any.
    std::optional<std::string> difference;
};

// `setup` prepares a machine; both then run in slices of `slice` steps until
// they stop by themselves or have run `limit` steps. The one with the JIT
// compiler begins with the native code in `cache`, if given.
template <typename Setup>
Pair run_both(Config c, Setup&& setup, std::int64_t limit, std::int64_t slice = 0,
              std::unique_ptr<NativeCache> cache = nullptr) {
    Pair p;
    c.jit = Jit::on;
    p.jit = std::make_unique<Observed>(c);
    if (p.jit->m.native_compiler() == nullptr) p.jit->m.set_native_compiler(demand_compiler(c));
    if (cache) p.jit->m.set_native_cache(std::move(cache));
    c.jit = Jit::off;
    p.plain = std::make_unique<Observed>(c);
    Machine& a = p.jit->m;
    Machine& b = p.plain->m;
    setup(a);
    setup(b);
    const auto differ = [&](const std::string& what, auto x, auto y) {
        if (x == y || p.difference) return;
        std::ostringstream s;
        s << what << ": " << x << " with and " << y << " without the JIT compiler";
        p.difference = s.str();
    };
    if (slice <= 0) slice = limit;
    for (std::int64_t done = 0; done < limit && !p.difference; done += slice) {
        const Word sa = a.run_loop(slice);
        const Word sb = b.run_loop(slice);
        // RAM fills up at another time, so nothing can be compared then.
        if (a.last_stop() == Stop::error && sa == fix(E_NO_MEM)) return p;
        if (b.last_stop() == Stop::error && sb == fix(E_NO_MEM)) return p;
        differ("signal", sa.raw, sb.raw);
        differ("stop", static_cast<int>(a.last_stop()), static_cast<int>(b.last_stop()));
        differ("steps", a.last_steps(), b.last_steps());
        differ("instructions", a.instructions(), b.instructions());
        differ("output", p.jit->out.str(), p.plain->out.str());
        differ("audits", p.jit->audits.str(), p.plain->audits.str());
        if (!p.difference) p.difference = compare_ram(a, b);
        if (a.last_stop() != Stop::limit) break;
    }
    return p;
}

// --- Generated programs --------------------------------------------------------

class Input {
public:
    explicit Input(std::span<const std::uint8_t> d) : d_{d} {}
    [[nodiscard]] bool empty() const noexcept { return i_ >= d_.size(); }
    std::uint8_t byte() noexcept { return empty() ? 0 : d_[i_++]; }
    int below(int n) noexcept { return byte() % n; }

private:
    std::span<const std::uint8_t> d_;
    std::size_t i_ = 0;
};

// Programs that mostly do not fail: they begin with a deep stack, use
// operands that fit, and loop. Everything else happens too, but seldom.
class Generator {
public:
    explicit Generator(Input& in) : in_{in}, quads_{static_cast<Raw>(24 + in.byte() % 100)} {}

    std::vector<Quad> program() {
        std::vector<Quad> rom;
        for (Raw q = 0; q < quads_; ++q) {
            const Raw next = in_.below(12) == 0 ? in_.byte() % quads_ : (q + 1) % quads_;
            rom.push_back(q < 14 ? push(value(), next_of(q)) : instruction(next));
        }
        return rom;
    }
    // A word for a stack or a message.
    Word value() {
        const std::uint8_t v = in_.byte();
        switch (in_.below(16)) {
            case 0:
                return Word::rom(v % ROM_BASE_OFS);  // #?, #nil, types, ...
            case 1:
            case 2:
                return Word::rom(ROM_BASE_OFS + v % quads_);
            case 3:
                return fix(static_cast<Num>(static_cast<std::uint64_t>(v) << in_.below(63)));
            case 4: {
                static constexpr std::array<Num, 8> EDGES{
                    0, 1, -1, 62, 63, 64, (Num{1} << 62) - 1, -(Num{1} << 62)};
                return fix(EDGES[v % EDGES.size()]);
            }
            case 5:
                return v % 2 == 0 ? TRUE : v % 4 == 1 ? NIL : UNDEF;
            default:
                return fix(static_cast<std::int8_t>(v) / 8);
        }
    }

private:
    static Word next_of(Raw q) { return Word::rom(ROM_BASE_OFS + q + 1); }
    static Quad instr(Op op, Word imm, Word next) {
        return Quad{INSTR_T, fix(static_cast<Num>(op)), imm, next};
    }
    static Quad push(Word v, Word next) { return instr(Op::push, v, next); }

    // A small index, seldom any index or no fixnum at all.
    Word index(int low, int high) {
        const std::uint8_t v = in_.byte();
        if (v >= 250) return value();
        if (v >= 240) return fix(in_.below(80) - 40);
        return fix(low + v % (high - low + 1));
    }
    Quad instruction(Raw next_quad) {
        const Word next = Word::rom(ROM_BASE_OFS + next_quad);
        const Word target = Word::rom(ROM_BASE_OFS + in_.byte() % quads_);
        static constexpr std::array<Word, 9> TYPES{FIXNUM_T, PAIR_T, INSTR_T, ACTOR_T,  PROXY_T,
                                                   DICT_T,   TYPE_T, STUB_T,  SPONSOR_T};
        switch (in_.below(40)) {
            case 0:
            case 1:
            case 2:
            case 3:
            case 4:
            case 5:
                return instr(Op::pick, index(-5, 9), next);
            case 6:
            case 7:
            case 8:
            case 9:
            case 10:
                return instr(Op::roll, index(-7, 7), next);
            case 11:
            case 12:
                return instr(Op::drop, index(0, 2), next);
            case 13:
            case 14:
            case 15:
            case 16:
            case 17:
            case 18:
                return push(value(), next);
            case 19:
            case 20:
                return instr(Op::dup, index(0, 4), next);
            case 21:
            case 22:
            case 23:
                return instr(Op::if_, target, next);
            case 24:
            case 25:
            case 26:
                return instr(Op::alu, in_.below(30) == 0 ? value() : fix(in_.below(13)), next);
            case 27:
            case 28:
                return instr(Op::cmp, in_.below(30) == 0 ? value() : fix(in_.below(6)), next);
            case 29:
                return instr(Op::eq, value(), next);
            case 30:
                return instr(Op::typeq, in_.below(30) == 0 ? value() : TYPES[in_.byte() % 9U],
                             next);
            case 31:
            case 32:
                return instr(Op::pair, index(-1, 4), next);
            case 33:
                return instr(Op::part, index(-1, 3), next);
            case 34:
                return instr(Op::nth, index(-3, 3), next);
            case 35:
                return instr(in_.below(2) == 0 ? Op::msg : Op::state, index(-3, 3), next);
            case 36:
                return instr(Op::quad, index(-4, 4), next);
            case 37:
                return instr(Op::jump, UNDEF, next);
            case 38:
                return instr(Op::assert_, value(), next);
            default:
                return rare(next);
        }
    }
    Quad rare(Word next) {
        switch (in_.below(8)) {
            case 0:
                return instr(Op::dict, fix(in_.below(5)), next);
            case 1:
                return instr(Op::deque, fix(in_.below(7)), next);
            case 2:
            case 3:
                return instr(Op::actor, fix(in_.below(5)), next);
            case 4:
                return instr(Op::end, fix(in_.below(3) - 1), UNDEF);
            case 5:
                return instr(Op::debug, UNDEF, next);
            case 6:
                return instr(Op::sponsor, fix(in_.below(7)), next);
            default:
                return Quad{value(), value(), value(), value()};
        }
    }

    Input& in_;
    Raw quads_;
};

// Runs one generated program both ways; with `warm`, then once more with the
// native code that the first run left.
inline Pair run_generated(std::span<const std::uint8_t> data, bool warm = false) {
    Input in{data};
    Config c;
    c.ram_init = 256;
    c.ram_max = std::uint64_t{1} << 16;
    c.refill = Refill::never;
    c.gc_free_divisor = 2;
    c.jit_checked = true;
    c.jit_threshold = 1 + static_cast<std::uint32_t>(in.below(3));
    c.quota_memory = in.below(4) == 0 ? 20 + 8 * in.byte() : 1 << 16;
    c.quota_cycles = in.below(4) == 0 ? 20 + 8 * in.byte() : 1 << 16;
    c.quota_events = 64;
    c.move_ram_on_alloc = in.below(4) == 0;
    // Sometimes stop in the middle of everything.
    const std::int64_t slice = in.below(3) == 0 ? 1 + in.byte() : 0;
    Generator g{in};
    const std::vector<Quad> rom = g.program();
    std::array<Word, 6> words{};
    for (Word& w : words)
        w = g.value();
    // Several handlers, which then run ahead, some with a sponsor of their own
    // that a handler of the same program controls.
    static constexpr std::array<int, 8> ACTORS{1, 1, 1, 2, 2, 3, 5, 9};
    const int actors = ACTORS[in.byte() % ACTORS.size()];
    static constexpr std::array<std::uint32_t, 6> LEADS{64, 64, 1000, 256, 17, 3};
    c.jit_lead = LEADS[in.byte() % LEADS.size()];
    const bool second_sponsor = in.below(3) == 0;
    const Num own_quota = in.below(2) == 0 ? 10 + 4 * in.byte() : 1 << 16;
    const auto setup = [&](Machine& m) {
        if (m.rom_write(ROM_BASE_OFS, rom) != E_OK) throw std::runtime_error("ROM full");
        // Messages with lists in lists, a capability, and a dictionary.
        const auto cons = [&m](Word a, Word b) {
            return m.reserve(Quad{PAIR_T, a, b, UNDEF}).value();
        };
        const Word dict = m.reserve(Quad{DICT_T, words[0], words[1], NIL}).value();
        const Word inner = cons(words[2], cons(words[3], NIL));
        Word msg = cons(device_cap(0), cons(inner, cons(words[4], cons(dict, words[5]))));
        Word second = SPONSOR;
        if (second_sponsor) {
            const Word quota =
                m.reserve(Quad{fix(own_quota), fix(32), fix(own_quota), UNDEF}).value();
            second = m.reserve(Quad{SPONSOR_T, quota, UNDEF, NIL}).value();
            const Word controller =
                m.reserve(Quad{ACTOR_T, Word::rom(ROM_BASE_OFS), inner, UNDEF}).value();
            m.set_sponsor_signal(
                second,
                m.reserve(Quad{SPONSOR, Machine::ptr_to_cap(controller), second, NIL}).value());
            msg = cons(second, msg);
        }
        for (int i = 0; i < actors; ++i) {
            const Word actor =
                m.reserve(Quad{ACTOR_T, Word::rom(ROM_BASE_OFS), inner, UNDEF}).value();
            const Word ep =
                m.reserve(Quad{i % 2 == 0 ? SPONSOR : second, Machine::ptr_to_cap(actor), msg, NIL})
                    .value();
            m.event_enqueue(ep);
        }
    };
    const std::int64_t limit = slice > 0 ? 25 * slice : 3000;  // comparing RAM takes longest
    if (!warm) return run_both(c, setup, limit, slice);
    const auto stored = std::make_shared<Stored>();
    Pair cold = run_both(c, setup, limit, slice, std::make_unique<MemoryCache>(stored));
    if (cold.difference) return cold;
    cold.jit->m.save_native_code();
    Pair again = run_both(c, setup, limit, slice, std::make_unique<MemoryCache>(stored));
    if (again.difference) again.difference = "with a warm cache: " + *again.difference;
    return again;
}

}  // namespace test
