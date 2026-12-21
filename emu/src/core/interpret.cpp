// The instructions (base §4.1), ported from uFork core.rs perform_op.
#include <cstdint>

#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"

namespace ufork {

namespace {

// The values that `if` treats as false (core.rs falsy).
constexpr bool falsy(Word v) noexcept {
    return v == FALSE || v == UNDEF || v == NIL || v == fix(0);
}

constexpr Word boolean(bool b) noexcept {
    return b ? TRUE : FALSE;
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
    const auto in = decode(get(ip));
    if (!in) return std::unexpected(in.error());
    const auto next = execute(*in);
    if (!next) return std::unexpected(next.error());
    if (fault_ != E_OK) return std::unexpected(fault_);
    set_ip(*next);
    return {};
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
        case Op::assert_:
            if (stack_pop() != in.imm) return std::unexpected(E_ASSERT);
            return in.next;
        default:
            return std::unexpected(E_BOUNDS);  // filled in by the following task groups
    }
}

}  // namespace ufork
