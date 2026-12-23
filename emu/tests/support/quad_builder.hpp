// Writes uFork code into ROM for tests: instructions by op-code, labels for
// forward references, data quads.
#pragma once

#include <initializer_list>
#include <map>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

#include "ufork/core/machine.hpp"
#include "ufork/word.hpp"

namespace test {

using namespace ufork;

// A word, or the ROM pointer of a label resolved when the code is built.
struct Ref {
    Word word = UNDEF;
    std::string label;

    Ref(Word w) : word{w} {}                     // NOLINT: implicit on purpose
    Ref(const char* l) : label{l} {}             // NOLINT: implicit on purpose
    Ref(std::string l) : label{std::move(l)} {}  // NOLINT: implicit on purpose
};

class QuadBuilder {
public:
    explicit QuadBuilder(Raw base = ROM_BASE_OFS) : base_{base} {}

    // The ROM pointer of the next quad.
    [[nodiscard]] Word here() const { return Word::rom(base_ + quads_.size()); }
    QuadBuilder& label(const std::string& name) {
        labels_[name] = base_ + quads_.size();
        return *this;
    }

    // An instruction that continues at the next quad.
    QuadBuilder& op(Op o, Ref imm = Word{UNDEF}) { return op_to(o, std::move(imm), next()); }
    // An instruction with an explicit continuation.
    QuadBuilder& op_to(Op o, Ref imm, Ref k) {
        return quad(Ref{INSTR_T}, Ref{fix(static_cast<Num>(o))}, std::move(imm), std::move(k));
    }
    template <typename Q>
        requires std::is_enum_v<Q>
    QuadBuilder& op(Op o, Q q) {
        return op(o, Ref{fix(static_cast<Num>(q))});
    }
    QuadBuilder& push(Ref v) { return op(Op::push, std::move(v)); }
    QuadBuilder& end_commit() { return op_to(Op::end, fix(1), UNDEF); }
    QuadBuilder& end_abort() { return op_to(Op::end, fix(-1), UNDEF); }
    QuadBuilder& end_stop() { return op_to(Op::end, fix(0), UNDEF); }
    QuadBuilder& quad(Ref t, Ref x, Ref y, Ref z) {
        quads_.push_back({std::move(t), std::move(x), std::move(y), std::move(z)});
        return *this;
    }

    [[nodiscard]] std::vector<Quad> build() const {
        std::vector<Quad> out;
        for (const auto& refs : quads_) {
            Quad q{};
            for (std::size_t f = 0; f < 4; ++f)
                q[f] = resolve(refs[f]);
            out.push_back(q);
        }
        return out;
    }
    // Writes the code into the machine's ROM at its base.
    void load(Machine& m) const {
        if (m.rom_write(base_, build()) != E_OK) throw std::runtime_error("ROM full");
    }
    [[nodiscard]] Word at(const std::string& name) const { return Word::rom(labels_.at(name)); }

private:
    [[nodiscard]] Ref next() const { return Ref{Word::rom(base_ + quads_.size() + 1)}; }
    [[nodiscard]] Word resolve(const Ref& r) const {
        if (r.label.empty()) return r.word;
        const auto it = labels_.find(r.label);
        if (it == labels_.end()) throw std::runtime_error("unknown label " + r.label);
        return Word::rom(it->second);
    }

    Raw base_;
    std::vector<std::array<Ref, 4>> quads_;
    std::map<std::string, Raw> labels_;
};

// Puts a continuation for a fresh actor with behavior `beh` at the head of
// the continuation queue, with an event from the root sponsor carrying `msg`,
// as process_event would; returns the continuation.
inline Word start_continuation(Machine& m, Word beh, Word msg = NIL, Word state = NIL) {
    const Word actor = m.reserve(Quad{ACTOR_T, beh, state, NIL}).value();
    const Word ep = m.reserve(Quad{SPONSOR, Machine::ptr_to_cap(actor), msg, NIL}).value();
    const Word effect = m.reserve(Quad{ACTOR_T, beh, state, NIL}).value();
    m.set_z(ep, effect);
    const Word kp = m.reserve(Quad{beh, NIL, ep, NIL}).value();
    m.set_k_first(kp);
    m.set_k_last(kp);
    return kp;
}

// An actor and an event to it from the root sponsor, both reserved without
// a sponsor; returns the actor's capability.
inline Word make_actor(Machine& m, Word beh, Word state = NIL) {
    return Machine::ptr_to_cap(m.reserve(Quad{ACTOR_T, beh, state, UNDEF}).value());
}
inline Word send(Machine& m, Word target, Word msg) {
    const Word ep = m.reserve(Quad{SPONSOR, target, msg, NIL}).value();
    m.event_enqueue(ep);
    return ep;
}
// A list in RAM, reserved without a sponsor.
inline Word list(Machine& m, std::initializer_list<Word> items, Word tail = NIL) {
    std::vector<Word> v(items);
    for (auto it = v.rbegin(); it != v.rend(); ++it) {
        tail = m.reserve(Quad{PAIR_T, *it, tail, UNDEF}).value();
    }
    return tail;
}
// The items of a list.
inline std::vector<Word> items(const Machine& m, Word l) {
    std::vector<Word> out;
    for (; m.typeq(PAIR_T, l); l = m.cdr(l))
        out.push_back(m.car(l));
    return out;
}

// Runs `n` instructions of the current continuation, as native code where
// there is any, stopping at the first error or when the continuation reaches
// a non-instruction.
inline Result<void> steps(Machine& m, int n) {
    for (int i = 0; i < n; ++i) {
        if (!m.typeq(INSTR_T, m.ip())) break;
        if (const std::int64_t done = m.run_native(n - i, false); done > 0) {
            i += static_cast<int>(done) - 1;
            continue;
        }
        if (auto r = m.perform_op(m.ip()); !r) return r;
    }
    return {};
}

// Loads the code at ROM 16, starts a continuation there and runs `n`
// instructions.
inline Result<void> run(Machine& m, const QuadBuilder& b, int n, Word msg = NIL, Word state = NIL) {
    b.load(m);
    start_continuation(m, Word::rom(ROM_BASE_OFS), msg, state);
    return steps(m, n);
}

// The stack of the current continuation, top first.
inline std::vector<Word> stack(const Machine& m) {
    std::vector<Word> out;
    for (Word p = m.sp(); m.typeq(PAIR_T, p); p = m.cdr(p))
        out.push_back(m.car(p));
    return out;
}

}  // namespace test
