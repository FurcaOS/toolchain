// The instructions (base §4.1), ported from uFork core.rs perform_op.
#include <cstdint>
#include <utility>
#include <vector>

#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"
#include "ufork/fixnum.hpp"

namespace ufork {

namespace {

// The values that `if` treats as false (core.rs falsy).
constexpr bool falsy(Word v) noexcept {
    return v == FALSE || v == UNDEF || v == NIL || v == fix(0);
}

constexpr Word boolean(bool b) noexcept {
    return b ? TRUE : FALSE;
}

using Num = std::int64_t;

// An index operand: a fixnum from −32 to 31 (core.rs).
Result<Num> index_operand(Word imm) noexcept {
    if (!imm.is_fix()) return std::unexpected(E_NOT_FIX);
    const Num n = imm.fix();
    if (n < -32 || n > 31) return std::unexpected(E_BOUNDS);
    return n;
}

// --- Lists (core.rs list_len, split_nth, extract_nth) ----------------------

Num list_len(const Machine& m, Word list) noexcept {
    Num n = 0;
    for (Word p = list; m.typeq(PAIR_T, p); p = m.cdr(p))
        ++n;
    return n;
}

// The `n`th pair of a list and its predecessor.
std::pair<Word, Word> split_nth(const Machine& m, Word lst, Num n) noexcept {
    Word nth = lst;
    Word pred = UNDEF;
    while (n > 1 && m.typeq(PAIR_T, nth)) {
        pred = nth;
        nth = m.cdr(nth);
        --n;
    }
    return {pred, nth};
}

// Item `n` of a list for n > 0, its tail `-n` for n < 0, the list for 0.
Word extract_nth(const Machine& m, Word lst, Num n) noexcept {
    Word p = lst;
    if (n == 0) return p;
    if (n > 0) {
        while (m.typeq(PAIR_T, p)) {
            if (--n <= 0) break;
            p = m.cdr(p);
        }
        return n == 0 ? m.car(p) : UNDEF;
    }
    while (m.typeq(PAIR_T, p)) {
        if (++n >= 0) break;
        p = m.cdr(p);
    }
    return n == 0 ? m.cdr(p) : UNDEF;
}

void set_cdr(Machine& m, Word pair, Word v) noexcept {
    m.set_y(pair, v);
}

// --- Stack (core.rs stack_roll, stack_dup) ---------------------------------

Result<void> stack_roll(Machine& m, Num n) noexcept {
    if (n > 1) {
        const Word sp = m.sp();
        const auto [pred, nth] = split_nth(m, sp, n);
        if (!m.typeq(PAIR_T, nth)) return m.stack_push(UNDEF);  // out of range
        set_cdr(m, pred, m.cdr(nth));
        set_cdr(m, nth, sp);
        m.set_sp(nth);
    } else if (n < -1) {
        const Word sp = m.sp();
        const Word nth = split_nth(m, sp, -n).second;
        if (!m.typeq(PAIR_T, nth)) {
            (void)m.stack_pop();  // out of range
            return {};
        }
        m.set_sp(m.cdr(sp));
        set_cdr(m, sp, m.cdr(nth));
        set_cdr(m, nth, sp);
    }
    return {};
}

Result<void> stack_dup(Machine& m, Num n) noexcept {
    if (n <= 0) return {};
    Word s = m.sp();
    const auto top = m.cons(m.car(s), NIL);
    if (!top) return std::unexpected(top.error());
    Word p = *top;
    s = m.cdr(s);
    for (--n; n > 0; --n) {
        const auto q = m.cons(m.car(s), NIL);
        if (!q) return std::unexpected(q.error());
        set_cdr(m, p, *q);
        p = *q;
        s = m.cdr(s);
    }
    set_cdr(m, p, m.sp());
    m.set_sp(*top);
    return {};
}

// --- Pairs (core.rs stack_pairs, stack_parts) ------------------------------

Result<void> stack_pairs(Machine& m, Num n) noexcept {
    if (n < 0) return m.stack_push(UNDEF);
    if (n == 0) return {};
    const auto lst = m.cons(m.stack_pop(), NIL);
    if (!lst) return std::unexpected(lst.error());
    Word p = *lst;
    for (; n > 1; --n) {
        const auto q = m.cons(m.stack_pop(), NIL);
        if (!q) return std::unexpected(q.error());
        set_cdr(m, p, *q);
        p = *q;
    }
    set_cdr(m, p, m.stack_pop());
    return m.stack_push(*lst);
}

Result<void> stack_parts(Machine& m, Num n) noexcept {
    Word s = m.stack_pop();  // the list to take apart
    if (n < 0) return m.stack_push(UNDEF);
    if (n == 0) return {};
    const auto lst = m.cons(m.car(s), NIL);
    if (!lst) return std::unexpected(lst.error());
    Word p = *lst;
    for (; n > 1; --n) {
        s = m.cdr(s);
        const auto q = m.cons(m.car(s), NIL);
        if (!q) return std::unexpected(q.error());
        set_cdr(m, p, *q);
        p = *q;
    }
    const auto rest = m.cons(m.cdr(s), m.sp());
    if (!rest) return std::unexpected(rest.error());
    set_cdr(m, p, *rest);
    m.set_sp(*lst);
    return {};
}

// --- ALU and comparison (core.rs VM_ALU, VM_CMP) ---------------------------

// The result of a two-operand `alu` qualifier on fixnums; #? for an unknown
// qualifier. `div` is handled by the caller, since it pushes two results.
Word alu2(Word imm, Num n, Num m) noexcept {
    if (!imm.is_fix()) return UNDEF;
    switch (static_cast<AluOp>(imm.fix())) {
        case AluOp::and_:
            return fix(n & m);
        case AluOp::or_:
            return fix(n | m);
        case AluOp::xor_:
            return fix(n ^ m);
        case AluOp::add:
            return fix(fixnum::add(n, m));
        case AluOp::sub:
            return fix(fixnum::sub(n, m));
        case AluOp::mul:
            return fix(fixnum::mul(n, m));
        case AluOp::lsl:
            return fix(fixnum::lsl(n, m));
        case AluOp::lsr:
            return fix(fixnum::lsr(n, m));
        case AluOp::asr:
            return fix(fixnum::asr(n, m));
        case AluOp::rol:
            return fix(fixnum::rol(n, m));
        case AluOp::ror:
            return fix(fixnum::ror(n, m));
        default:
            return UNDEF;
    }
}

Word compare(Word imm, Word v, Word w) noexcept {
    if (is_qualifier(imm, CmpOp::eq)) return boolean(v == w);
    if (is_qualifier(imm, CmpOp::ne)) return boolean(v != w);
    if (!v.is_fix() || !w.is_fix() || !imm.is_fix()) return UNDEF;
    const Num n = v.fix();
    const Num m = w.fix();
    switch (static_cast<CmpOp>(imm.fix())) {
        case CmpOp::ge:
            return boolean(n >= m);
        case CmpOp::gt:
            return boolean(n > m);
        case CmpOp::lt:
            return boolean(n < m);
        case CmpOp::le:
            return boolean(n <= m);
        default:
            return UNDEF;
    }
}

// --- Dictionaries (core.rs dict_*) -----------------------------------------

bool dict_has(const Machine& m, Word dict, Word key) noexcept {
    for (Word d = dict; m.typeq(DICT_T, d); d = m.z(d)) {
        if (m.x(d) == key) return true;
    }
    return false;
}

Word dict_get(const Machine& m, Word dict, Word key) noexcept {
    for (Word d = dict; m.typeq(DICT_T, d); d = m.z(d)) {
        const Quad e = m.get(d);
        if (e[X] == key) return e[Y];
    }
    return UNDEF;
}

Result<Word> dict_add(Machine& m, Word dict, Word key, Word value) noexcept {
    return m.alloc(Quad{DICT_T, key, value, dict});
}

// The entries before `key` are copied onto the entries after it, in their
// order; with `key` missing the copy ends in #nil. core.rs recurses; this
// loop allocates the same quads in the same order.
Result<Word> dict_del(Machine& m, Word dict, Word key) noexcept {
    std::vector<Quad> before;
    Word rest = NIL;
    for (Word d = dict; m.typeq(DICT_T, d); d = m.z(d)) {
        const Quad e = m.get(d);
        if (e[X] == key) {
            rest = e[Z];
            break;
        }
        before.push_back(e);
    }
    for (auto it = before.rbegin(); it != before.rend(); ++it) {
        const auto d = dict_add(m, rest, (*it)[X], (*it)[Y]);
        if (!d) return d;
        rest = *d;
    }
    return rest;
}

Result<Word> dict_set(Machine& m, Word dict, Word key, Word value) noexcept {
    Word d = dict;
    if (dict_has(m, dict, key)) {
        const auto r = dict_del(m, dict, key);
        if (!r) return r;
        d = *r;
    }
    return dict_add(m, d, key, value);
}

// --- Deques (core.rs deque_*): a pair of a front list and a reversed back --

bool deque_empty(const Machine& m, Word dq) noexcept {
    if (!m.typeq(PAIR_T, dq)) return true;
    return !(m.typeq(PAIR_T, m.car(dq)) || m.typeq(PAIR_T, m.cdr(dq)));
}

// Takes an item from the front (`pop`) or the back (`pull`); #? when empty.
// When the near list is empty, the far list is moved onto it first.
Result<std::pair<Word, Word>> deque_take(Machine& m, Word dq, bool front) noexcept {
    if (m.typeq(PAIR_T, dq)) {
        Word near = front ? m.car(dq) : m.cdr(dq);
        Word far = front ? m.cdr(dq) : m.car(dq);
        if (!m.typeq(PAIR_T, near)) {
            for (; m.typeq(PAIR_T, far); far = m.cdr(far)) {
                const auto p = m.cons(m.car(far), near);
                if (!p) return std::unexpected(p.error());
                near = *p;
            }
        }
        if (m.typeq(PAIR_T, near)) {
            const Word item = m.car(near);
            near = m.cdr(near);
            const auto out = front ? m.cons(near, far) : m.cons(far, near);
            if (!out) return std::unexpected(out.error());
            return std::pair{*out, item};
        }
    }
    return std::pair{dq, UNDEF};
}

// Adds an item at the front (`push`) or the back (`put`).
Result<Word> deque_give(Machine& m, Word dq, Word item, bool front) noexcept {
    Word f = m.car(dq);
    Word b = m.cdr(dq);
    const auto p = m.cons(item, front ? f : b);
    if (!p) return p;
    (front ? f : b) = *p;
    return m.cons(f, b);
}

}  // namespace

// Follows a chain of resolved forward references ("promises"), at most
// three hops (core.rs follow_fwd).
Result<Word> Machine::follow_fwd(Word v) const noexcept {
    Word fwd = v;
    for (int hop = 0; fwd.is_ptr() || fwd.is_cap(); ++hop) {
        const Quad q = get(fwd);
        const bool is_fwd_ref =
            q[T] == FWD_REF_T && q[X] == UNDEF && q[Y] == UNDEF && !q[Z].is_fix();
        if (!is_fwd_ref) break;
        if (q[Z] == UNDEF) return std::unexpected(E_NOT_PTR);  // unresolved
        if (hop >= 3) return std::unexpected(E_BOUNDS);
        fwd = q[Z];
    }
    return fwd;
}

Result<void> Machine::count_cpu_cycles(std::int64_t cost) noexcept {
    const Word sponsor = event_sponsor(ep());
    const Word limit = sponsor_cycles(sponsor);
    const std::int64_t n = limit.is_fix() ? limit.fix() : 0;
    if (cost > n) return std::unexpected(E_CPU_LIM);
    set_sponsor_cycles(sponsor, fix(n - cost));
    return {};
}

Result<void> Machine::perform_op(Word ip) noexcept {
    clear_fault();
    if (auto r = count_cpu_cycles(1); !r) return r;
    const auto in = fetch(ip);
    if (!in) return std::unexpected(in.error());
    const auto next = execute(*in);
    if (!next) return std::unexpected(next.error());
    if (fault_ != E_OK) return std::unexpected(fault_);
    set_ip(*next);
    return {};
}

// Fills the cache entry of a ROM quad on its first execution; errors are
// not kept.
Result<Instr> Machine::fetch(Word ip) noexcept {
    if (!config_.decoded_cache || !ip.is_rom() || ip.ofs() >= rom_.size()) {
        return decode(get(ip));
    }
    const Raw q = ip.ofs();
    if (q < decoded_.size() && decoded_[q].valid) return decoded_[q].in;
    const auto in = decode(rom_[q]);
    if (!in) return in;
    if (decoded_.size() < rom_.size()) {
        try {
            decoded_.resize(rom_.size());
        } catch (...) {
            return in;  // run without the cache
        }
    }
    // The rest of the entry stays: native code from a cache comes earlier.
    decoded_[q].in = *in;
    decoded_[q].valid = true;
    return in;
}

// `quad n`: makes a quad of n fields for n of 1 to 4, takes one apart for
// -1 to -4, and pushes #? otherwise (core.rs VM_QUAD).
Result<void> Machine::quad_op(Word imm) noexcept {
    if (!imm.is_fix()) return stack_push(UNDEF);
    const Num n = imm.fix();
    if (n >= 1 && n <= 4) {
        const Word t = stack_pop();
        const Word x = n > 1 ? stack_pop() : UNDEF;
        const Word y = n > 2 ? stack_pop() : UNDEF;
        const Word z = n > 3 ? stack_pop() : UNDEF;
        if (!t.is_ptr()) return stack_push(UNDEF);  // a type is a pointer
        const Quad tq = get(t);
        if (tq[T] != TYPE_T || tq[X] != fix(n - 1)) return stack_push(UNDEF);  // type or arity
        const auto v = alloc(Quad{t, x, y, z});
        if (!v) return std::unexpected(v.error());
        return stack_push(*v);
    }
    if (n <= -1 && n >= -4) {
        const Word v = stack_pop();
        const Quad q = get(v.is_ptr() ? v : UNDEF);
        for (Num f = -n - 1; f >= 0; --f) {
            if (auto r = stack_push(q[static_cast<std::size_t>(f)]); !r) return r;
        }
        return {};
    }
    return stack_push(UNDEF);  // bad field count
}

Result<void> Machine::alu_op(Word imm) noexcept {
    if (is_qualifier(imm, AluOp::not_)) {
        const Word v = stack_pop();
        return stack_push(v.is_fix() ? fix(~v.fix()) : UNDEF);
    }
    const Word w = stack_pop();
    const Word v = stack_pop();
    if (is_qualifier(imm, AluOp::div)) {
        // n d -> r q, the quotient on top (vm.md, alu div); #? #? for 0.
        const auto qr =
            v.is_fix() && w.is_fix() ? fixnum::div_euclid(v.fix(), w.fix()) : std::nullopt;
        if (auto r = stack_push(qr ? fix(qr->second) : UNDEF); !r) return r;
        return stack_push(qr ? fix(qr->first) : UNDEF);
    }
    if (!v.is_fix() || !w.is_fix()) return stack_push(UNDEF);
    return stack_push(alu2(imm, v.fix(), w.fix()));
}

Result<void> Machine::dict_op(Word imm) noexcept {
    if (!imm.is_fix()) return std::unexpected(E_BOUNDS);
    switch (static_cast<DictOp>(imm.fix())) {
        case DictOp::has: {
            const Word key = stack_pop();
            const Word dict = stack_pop();
            return stack_push(boolean(dict_has(*this, dict, key)));
        }
        case DictOp::get: {
            const Word key = stack_pop();
            const Word dict = stack_pop();
            return stack_push(dict_get(*this, dict, key));
        }
        case DictOp::add:
        case DictOp::set: {
            const Word value = stack_pop();
            const Word key = stack_pop();
            const Word dict = stack_pop();
            const auto d = is_qualifier(imm, DictOp::add) ? dict_add(*this, dict, key, value)
                                                          : dict_set(*this, dict, key, value);
            if (!d) return std::unexpected(d.error());
            return stack_push(*d);
        }
        case DictOp::del: {
            const Word key = stack_pop();
            const Word dict = stack_pop();
            const auto d = dict_del(*this, dict, key);
            if (!d) return std::unexpected(d.error());
            return stack_push(*d);
        }
        default:
            return std::unexpected(E_BOUNDS);  // unknown dict op
    }
}

Result<void> Machine::deque_op(Word imm) noexcept {
    if (!imm.is_fix()) return std::unexpected(E_BOUNDS);
    switch (const auto q = static_cast<DequeOp>(imm.fix())) {
        case DequeOp::new_:
            return stack_push(EMPTY_DQ);
        case DequeOp::empty:
            return stack_push(boolean(deque_empty(*this, stack_pop())));
        case DequeOp::push:
        case DequeOp::put: {
            const Word item = stack_pop();
            const Word old = stack_pop();
            const auto dq = deque_give(*this, old, item, q == DequeOp::push);
            if (!dq) return std::unexpected(dq.error());
            return stack_push(*dq);
        }
        case DequeOp::pop:
        case DequeOp::pull: {
            const auto r = deque_take(*this, stack_pop(), q == DequeOp::pop);
            if (!r) return std::unexpected(r.error());
            if (auto p = stack_push(r->first); !p) return p;
            return stack_push(r->second);
        }
        case DequeOp::len: {
            const Word dq = stack_pop();
            return stack_push(fix(list_len(*this, car(dq)) + list_len(*this, cdr(dq))));
        }
        default:
            return std::unexpected(E_BOUNDS);  // unknown deque op
    }
}

// The RAM pointer of the actor of the current event, #? without an event.
Word Machine::self_ptr() const noexcept {
    const Word e = ep();
    if (!e.is_ram()) return UNDEF;
    return cap_to_ptr(event_target(e));
}

// Returns the next instruction pointer.
Result<Word> Machine::execute(const Instr& in) noexcept {
    switch (in.op) {
        case Op::debug:
            return in.next;
        case Op::jump: {
            const Word k = stack_pop();
            if (!typeq(INSTR_T, k)) return std::unexpected(E_NOT_EXE);
            return k;
        }
        case Op::push: {
            const auto v = follow_fwd(in.imm);
            if (!v) return std::unexpected(v.error());
            if (auto r = stack_push(*v); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::if_:
            return falsy(stack_pop()) ? in.next : in.imm;
        case Op::typeq: {
            if (!typeq(TYPE_T, in.imm)) return std::unexpected(E_NO_TYPE);
            const Word v = stack_pop();
            if (auto r = stack_push(boolean(typeq(in.imm, v))); !r)
                return std::unexpected(r.error());
            return in.next;
        }
        case Op::eq: {
            const Word v = stack_pop();
            if (auto r = stack_push(boolean(in.imm == v)); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::pick: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            Word r = UNDEF;
            if (*n > 0) {
                r = extract_nth(*this, sp(), *n);
            } else if (*n < 0) {
                r = stack_peek();
                if (auto rr = stack_roll(*this, *n); !rr) return std::unexpected(rr.error());
            }
            if (auto rr = stack_push(r); !rr) return std::unexpected(rr.error());
            return in.next;
        }
        case Op::roll: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            if (auto r = stack_roll(*this, *n); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::dup: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            if (auto r = stack_dup(*this, *n); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::drop: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            for (Num i = *n; i > 0; --i)
                (void)stack_pop();
            return in.next;
        }
        case Op::pair: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            if (auto r = stack_pairs(*this, *n); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::part: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            if (auto r = stack_parts(*this, *n); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::nth: {
            const Word lst = stack_pop();
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            if (auto r = stack_push(extract_nth(*this, lst, *n)); !r) {
                return std::unexpected(r.error());
            }
            return in.next;
        }
        case Op::quad:
            if (auto r = quad_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::alu:
            if (auto r = alu_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::cmp: {
            const Word w = stack_pop();
            const Word v = stack_pop();
            if (auto r = stack_push(compare(in.imm, v, w)); !r) return std::unexpected(r.error());
            return in.next;
        }
        case Op::dict:
            if (auto r = dict_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::deque:
            if (auto r = deque_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::msg:
        case Op::state: {
            const auto n = index_operand(in.imm);
            if (!n) return std::unexpected(n.error());
            const Word from = in.op == Op::msg ? event_message(ep()) : y(self_ptr());
            if (auto r = stack_push(extract_nth(*this, from, *n)); !r) {
                return std::unexpected(r.error());
            }
            return in.next;
        }
        case Op::sponsor:
            if (auto r = sponsor_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::actor:
            if (auto r = actor_op(in.imm); !r) return std::unexpected(r.error());
            return in.next;
        case Op::end:
            return end_op(in.imm);
        case Op::assert_:
            if (stack_pop() != in.imm) return std::unexpected(E_ASSERT);
            return in.next;
        default:
            return std::unexpected(E_BOUNDS);  // decode() admits only known op-codes
    }
}

}  // namespace ufork
