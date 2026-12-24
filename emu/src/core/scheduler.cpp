// The scheduler (uFork scheduler.md; core.rs dispatch_event, process_event,
// execute_instruction, end_continuation). Each step executes one
// instruction of the continuation at the head of the continuation queue,
// then dispatches one event from the head of the event queue.
#include <algorithm>
#include <cstdint>

#include "ufork/core/machine.hpp"

namespace ufork {

void Machine::inbox_event(Word ep) noexcept {
    z_queue_put(cap_to_ptr(event_target(ep)), ep);
}

void Machine::waiting_event(Word ep) noexcept {
    z_queue_put(event_sponsor(ep), ep);
}

Result<void> Machine::dispatch_event() noexcept {
    const Word ep = e_first();
    if (!ep.is_ram()) return {};  // no events
    const Quad event = get(ep);
    const Word sponsor = event[T];
    const Word target = event[X];
    set_e_first(event[Z]);
    if (!event[Z].is_ram()) set_e_last(NIL);
    if (const Word sig = sponsor_signal(sponsor); sig.is_fix()) {  // suspended
        if (sig != fix(0)) waiting_event(ep);  // defer; a stopped sponsor's events are dropped
        return {};
    }
    if (z(cap_to_ptr(target)) != UNDEF) {  // the actor is busy
        inbox_event(ep);
        return {};
    }
    if (auto r = process_event(sponsor, target, ep); !r) {
        waiting_event(ep);
        if (!report_error(sponsor, r.error())) return r;  // signal the root sponsor
    }
    return {};
}

Result<void> Machine::process_event(Word sponsor, Word target, Word ep) noexcept {
    if (auto r = charge_event(sponsor); !r) return r;
    if (is_device(target)) return device_event(target, ep);
    // Begin the actor's transaction.
    const Word ptr = cap_to_ptr(target);
    set_z(ptr, NIL);  // busy
    Quad actor = get(ptr);
    actor[Z] = NIL;  // an empty outbox
    const auto effect = reserve(actor);
    if (!effect) return std::unexpected(E_NO_MEM);
    set_z(ep, *effect);
    const auto kp = reserve(Quad{actor[X], NIL, ep, NIL});
    if (!kp) return std::unexpected(E_NO_MEM);
    cont_enqueue(*kp);
    return {};
}

Result<void> Machine::execute_instruction() noexcept {
    const Word kp = k_first();
    if (!kp.is_ram()) return {};  // no continuations
    const Quad k = get(kp);
    const Word ep = k[Y];
    const Word target = event_target(ep);
    const Word sponsor = event_sponsor(ep);
    if (const Word sig = sponsor_signal(sponsor); sig.is_fix()) {
        suspend_turn(kp, target, sig);
        return {};
    }
    if (trace_fn_) trace_fn_(k[T], k[X]);
    ++instructions_;
    const auto r = perform_op(k[T]);
    if (r) {
        if (typeq(INSTR_T, t(kp))) {
            cont_rotate();  // round robin
        } else {
            (void)cont_dequeue();
            end_continuation(kp, target);
        }
        return {};
    }
    const Error e = r.error();
    // RAM exhaustion also goes to the signal (ufork-garbage-collection spec),
    // where core.rs only audits it.
    if (is_recoverable(e) || e == E_NO_MEM) return abort_turn(kp, target, sponsor, e);
    (void)audit_abort(e, fix(e));
    (void)cont_dequeue();
    end_continuation(kp, target);
    return {};
}

// The turn of a continuation whose sponsor is suspended or stopped.
void Machine::suspend_turn(Word kp, Word target, Word signal) noexcept {
    const Word ep = y(kp);
    (void)actor_abort();
    if (signal != fix(0)) {  // not stopped: retry the event when resumed
        waiting_event(ep);
        set_ep(UNDEF);
    }
    (void)cont_dequeue();
    end_continuation(kp, target);
}

// The turn of a continuation whose sponsor has run out of a quota.
Result<void> Machine::abort_turn(Word kp, Word target, Word sponsor, Error e) noexcept {
    const Word ep = y(kp);
    (void)actor_abort();
    waiting_event(ep);  // retry when the sponsor is refilled
    set_ep(UNDEF);      // detach the event from the continuation
    (void)cont_dequeue();
    end_continuation(kp, target);
    if (!report_error(sponsor, e)) return std::unexpected(e);  // the root sponsor
    return {};
}

// The turn of a continuation that is ahead: accounts for the next of the
// instructions that native code has executed, as if it were executed now. If
// a quota does not suffice, the transaction is aborted, and with it all that
// was done ahead.
Result<void> Machine::take_turn() noexcept {
    const Word kp = k_first();
    const Word ep = y(kp);
    const Word sponsor = event_sponsor(ep);
    if (const Word sig = sponsor_signal(sponsor); sig.is_fix()) {
        suspend_turn(kp, event_target(ep), sig);
        return {};
    }
    ++instructions_;
    ++native_instructions_;
    if (!count_cpu_cycles(1)) return abort_turn(kp, event_target(ep), sponsor, E_CPU_LIM);
    Lead& lead = leads_[0];
    const std::uint8_t* costs = &path_costs_[lead.costs[lead.path]];
    if (const std::int64_t cost = costs[1 + lead.at]; cost > 0) {
        const Word memory = sponsor_memory(sponsor);
        const std::int64_t n = memory.is_fix() ? memory.fix() : 0;
        if (cost > n) {
            if (n > 0) set_sponsor_memory(sponsor, fix(0));  // it was charged quad by quad
            return abort_turn(kp, event_target(ep), sponsor, E_MEM_LIM);
        }
        set_sponsor_memory(sponsor, fix(n - cost));
        ahead_quads_ -= cost;
    }
    if (++lead.at == costs[0]) {
        lead.at = 0;
        ++lead.path;
    }
    --lead.left;
    --ahead_;
    cont_rotate();
    return {};
}

// Takes up to `most` turns of continuations that are ahead, one after the
// other, as take_turn does, while no event waits. Stops before one that is
// not ahead, or whose sponsor has a signal or not enough quota. Returns how
// many it took.
std::int64_t Machine::take_turns(std::int64_t most) noexcept {
    std::int64_t taken = 0;
    std::int64_t quads = 0;
    Word sponsor = UNDEF;
    std::int64_t cycles = 0;
    std::int64_t memory = 0;
    const auto store = [&] {
        if (sponsor == UNDEF) return;
        set_sponsor_cycles(sponsor, fix(cycles));
        set_sponsor_memory(sponsor, fix(memory));
    };
    while (taken < most) {
        Lead& lead = leads_[0];
        if (lead.left == 0) break;
        if (lead.sponsor != sponsor) {
            store();
            sponsor = UNDEF;
            const Word c = sponsor_cycles(lead.sponsor);
            const Word m = sponsor_memory(lead.sponsor);
            if (sponsor_signal(lead.sponsor).is_fix() || !c.is_fix() || !m.is_fix()) break;
            sponsor = lead.sponsor;
            cycles = c.fix();
            memory = m.fix();
        }
        const std::uint8_t* costs = &path_costs_[lead.costs[lead.path]];
        const std::int64_t cost = costs[1 + lead.at];
        if (cycles < 1 || memory < cost) break;
        --cycles;
        memory -= cost;
        quads += cost;
        if (++lead.at == costs[0]) {
            lead.at = 0;
            ++lead.path;
        }
        --lead.left;
        ++taken;
        leads_.rotate();
    }
    store();
    instructions_ += taken;
    native_instructions_ += taken;
    ahead_ -= taken;
    ahead_quads_ -= quads;
    // The queue in RAM has not moved yet: cut it at its new head.
    if (const Word first = leads_[0].kp; first != k_first()) {
        const Word last = leads_[leads_.size() - 1].kp;
        set_z(k_last(), k_first());
        set_z(last, NIL);
        set_k_first(first);
        set_k_last(last);
    }
    return taken;
}

void Machine::refill_root() noexcept {
    set_sponsor_memory(SPONSOR, fix(static_cast<std::int64_t>(config_.quota_memory)));
    set_sponsor_events(SPONSOR, fix(static_cast<std::int64_t>(config_.quota_events)));
    set_sponsor_cycles(SPONSOR, fix(static_cast<std::int64_t>(config_.quota_cycles)));
}

Signal Machine::run_loop(std::int64_t limit) noexcept {
    if (config_.refill == Refill::always) refill_root();
    resume_sponsor(SPONSOR, UNDEF);
    stop_ = Stop::limit;
    steps_ = 0;
    for (; limit <= 0 || steps_ < limit; ++steps_) {
        if (!k_first().is_ram() && !e_first().is_ram()) {
            if (poll_devices()) continue;  // host work pending: wait for it
            gc_collect();                  // before becoming idle, as core.rs
            set_sponsor_signal(SPONSOR, fix(E_OK));
            stop_ = Stop::idle;
            break;
        }
        if (steps_ % BUSY_POLL_STEPS == BUSY_POLL_STEPS - 1) (void)poll_devices(false);
        // A long transaction makes garbage that waiting for its end would
        // let fill RAM: no instruction is half done here (design P3).
        if (steps_ % GC_CHECK_STEPS == GC_CHECK_STEPS - 1) gc_maybe();
        bool ahead = false;
        if (native_ && k_first().is_ram()) {
            // Without an entry, the queue was not made by cont_enqueue.
            ahead = leads_.size() > 0 && leads_[0].left > 0;
            if (ahead) {
                // Native code has executed the instruction of this turn.
            } else if (k_first() != k_last() || e_first().is_ram()) {
                ahead = run_ahead();
            } else if (const void* code = current_native_code(); code != nullptr) {
                // The scheduler has no choice, and nothing that native code
                // does changes that. With pending host work, it runs up to the
                // step of the next poll.
                const bool pending = work_pending();
                std::int64_t most = BUSY_POLL_STEPS - 1 - steps_ % BUSY_POLL_STEPS;
                if (most == 0) most = BUSY_POLL_STEPS;
                if (!pending) most = INT64_MAX;
                if (limit > 0) most = std::min(most, limit - steps_);
                if (const std::int64_t n = run_native(code, most, !pending); n > 0) {
                    const bool passed_check =
                        (steps_ + 1) / GC_CHECK_STEPS < (steps_ + n) / GC_CHECK_STEPS;
                    steps_ += n - 1;  // the loop counts one
                    if (passed_check) gc_maybe();
                    continue;
                }
            }
        }
        if (ahead && !e_first().is_ram()) {
            // Up to the step of the next poll and check for garbage.
            static_assert(GC_CHECK_STEPS == BUSY_POLL_STEPS);
            std::int64_t most = GC_CHECK_STEPS - (steps_ + 1) % GC_CHECK_STEPS;
            if (limit > 0) most = std::min(most, limit - steps_);
            if (const std::int64_t n = take_turns(most); n > 0) {
                steps_ += n - 1;  // the loop counts one
                continue;
            }
        }
        if (!(ahead ? take_turn() : execute_instruction()) || !dispatch_event()) {
            stop_ = Stop::error;
            break;
        }
    }
    return sponsor_signal(SPONSOR);
}

void Machine::end_continuation(Word kp, Word target) noexcept {
    for (Word sp = x(kp); typeq(PAIR_T, sp);) {  // free the stack
        const Word p = sp;
        sp = cdr(p);
        release(p);
    }
    if (const Word ep = y(kp); ep.is_ram()) release(ep);
    release(kp);
    // Release the actor: its deferred events go to the front of the queue.
    const Word actor = cap_to_ptr(target);
    prepend_events(z(actor));
    set_z(actor, UNDEF);
    gc_maybe();  // between transactions
}

}  // namespace ufork
