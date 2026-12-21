// Sponsors, quotas and signals (uFork core.rs; sponsor.md).
#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"

namespace ufork {

namespace {

std::int64_t fix_or_zero(Word w) noexcept {
    return w.is_fix() ? w.fix() : 0;
}

}  // namespace

bool is_recoverable(Error e) noexcept {
    return e == E_MEM_LIM || e == E_CPU_LIM || e == E_MSG_LIM || e == E_STOP;
}

Result<Word> Machine::new_sponsor() noexcept {
    const auto quota = alloc(Quad{fix(0), fix(0), fix(0), UNDEF});
    if (!quota) return quota;
    return alloc(Quad{SPONSOR_T, *quota, fix(0), NIL});
}

Result<Word> Machine::new_event(Word sponsor, Word target, Word msg) noexcept {
    if (!typeq(ACTOR_T, target)) return std::unexpected(E_NOT_CAP);
    return alloc(Quad{sponsor, target, msg, NIL});
}

Result<void> Machine::reclaim_sponsor(Word ctl, Word per) noexcept {
    if (!ctl.is_ram() || !per.is_ram()) return std::unexpected(E_NOT_RAM);
    const Word pm = sponsor_memory(per);
    const Word pe = sponsor_events(per);
    const Word pc = sponsor_cycles(per);
    if (!pm.is_fix() || !pe.is_fix() || !pc.is_fix()) return std::unexpected(E_NOT_FIX);
    set_sponsor_memory(ctl, fix(fix_or_zero(sponsor_memory(ctl)) + pm.fix()));
    set_sponsor_events(ctl, fix(fix_or_zero(sponsor_events(ctl)) + pe.fix()));
    set_sponsor_cycles(ctl, fix(fix_or_zero(sponsor_cycles(ctl)) + pc.fix()));
    set_sponsor_memory(per, fix(0));
    set_sponsor_events(per, fix(0));
    set_sponsor_cycles(per, fix(0));
    return {};
}

void Machine::resume_sponsor(Word sponsor, Word signal) noexcept {
    inject_events(z(sponsor));  // release the waiting events
    set_z(sponsor, NIL);
    set_sponsor_signal(sponsor, signal);
}

bool Machine::report_error(Word sponsor, Error error) noexcept {
    const Word sig = sponsor_signal(sponsor);
    set_sponsor_signal(sponsor, fix(error));
    if (sig.is_ram()) {
        event_enqueue(sig);  // notify the controller
        return true;
    }
    return false;  // the root sponsor
}

Result<void> Machine::charge_event(Word sponsor) noexcept {
    const std::int64_t n = fix_or_zero(sponsor_events(sponsor));
    if (n <= 0) return std::unexpected(E_MSG_LIM);
    set_sponsor_events(sponsor, fix(n - 1));
    return {};
}

// `sponsor memory`, `events` and `cycles`: moves `n` of a quota from the
// event's sponsor to the sponsor on the stack.
Result<void> Machine::transfer_quota(Word (Machine::*get_q)(Word) const noexcept,
                                     void (Machine::*set_q)(Word, Word) noexcept,
                                     Error limit_error) noexcept {
    const Word num = stack_pop();
    if (!num.is_fix()) return std::unexpected(E_NOT_FIX);
    const std::int64_t n = num.fix();
    if (n < 0) return std::unexpected(E_BOUNDS);
    const Word per = stack_peek();
    if (!typeq(SPONSOR_T, per)) return std::unexpected(E_BOUNDS);
    const Word ctl = event_sponsor(ep());
    const std::int64_t limit = fix_or_zero((this->*get_q)(ctl));
    if (n >= limit) return std::unexpected(limit_error);
    (this->*set_q)(ctl, fix(limit - n));
    (this->*set_q)(per, fix(fix_or_zero((this->*get_q)(per)) + n));
    return {};
}

Result<void> Machine::sponsor_op(Word imm) noexcept {
    if (!imm.is_fix()) return std::unexpected(E_BOUNDS);
    switch (static_cast<SponsorOp>(imm.fix())) {
        case SponsorOp::new_: {
            const auto s = new_sponsor();
            if (!s) return std::unexpected(s.error());
            return stack_push(*s);
        }
        case SponsorOp::memory:
            return transfer_quota(&Machine::sponsor_memory, &Machine::set_sponsor_memory,
                                  E_MEM_LIM);
        case SponsorOp::events:
            return transfer_quota(&Machine::sponsor_events, &Machine::set_sponsor_events,
                                  E_MSG_LIM);
        case SponsorOp::cycles:
            return transfer_quota(&Machine::sponsor_cycles, &Machine::set_sponsor_cycles,
                                  E_CPU_LIM);
        case SponsorOp::reclaim: {
            const Word per = stack_peek();
            if (!typeq(SPONSOR_T, per)) return std::unexpected(E_BOUNDS);
            return reclaim_sponsor(event_sponsor(ep()), per);
        }
        case SponsorOp::start: {
            const Word ctl = stack_pop();
            if (!typeq(ACTOR_T, ctl)) return std::unexpected(E_NOT_CAP);
            const Word per = stack_pop();
            if (!typeq(SPONSOR_T, per)) return std::unexpected(E_BOUNDS);
            if (!sponsor_signal(per).is_fix()) return std::unexpected(E_NOT_FIX);
            const auto evt = new_event(event_sponsor(ep()), ctl, per);
            if (!evt) return std::unexpected(evt.error());
            resume_sponsor(per, *evt);
            return {};
        }
        case SponsorOp::stop: {
            const Word per = stack_pop();
            if (!typeq(SPONSOR_T, per)) return std::unexpected(E_BOUNDS);
            if (auto r = reclaim_sponsor(event_sponsor(ep()), per); !r) return r;
            set_sponsor_signal(per, fix(0));  // marked for removal
            return {};
        }
        default:
            return std::unexpected(E_BOUNDS);  // unknown sponsor op
    }
}

}  // namespace ufork
