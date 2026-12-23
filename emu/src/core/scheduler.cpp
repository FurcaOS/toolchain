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
    if (const Word sig = sponsor_signal(sponsor); sig.is_fix()) {  // suspended
        (void)actor_abort();
        if (sig != fix(0)) {  // not stopped: retry the event when resumed
            waiting_event(ep);
            set_ep(UNDEF);
        }
        (void)cont_dequeue();
        end_continuation(kp, target);
        return {};
    }
    if (trace_fn_) trace_fn_(k[T], k[X]);
    ++instructions_;
    const auto r = perform_op(k[T]);
    if (r) {
        (void)cont_dequeue();
        if (typeq(INSTR_T, t(kp))) {
            cont_enqueue(kp);  // round robin
        } else {
            end_continuation(kp, target);
        }
        return {};
    }
    const Error e = r.error();
    // RAM exhaustion also goes to the signal (ufork-garbage-collection spec),
    // where core.rs only audits it.
    if (is_recoverable(e) || e == E_NO_MEM) {
        (void)actor_abort();
        waiting_event(ep);  // retry when the sponsor is refilled
        set_ep(UNDEF);      // detach the event from the continuation
        (void)cont_dequeue();
        end_continuation(kp, target);
        if (!report_error(sponsor, e)) return std::unexpected(e);  // the root sponsor
        return {};
    }
    (void)audit_abort(e, fix(e));
    (void)cont_dequeue();
    end_continuation(kp, target);
    return {};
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
        if (native_) {
            // With pending host work, up to the step of the next poll.
            const bool pending = work_pending();
            std::int64_t most = BUSY_POLL_STEPS - 1 - steps_ % BUSY_POLL_STEPS;
            if (most == 0) most = BUSY_POLL_STEPS;
            if (!pending) most = INT64_MAX;
            if (limit > 0) most = std::min(most, limit - steps_);
            if (const std::int64_t n = run_native(most, !pending); n > 0) {
                const bool passed_check =
                    (steps_ + 1) / GC_CHECK_STEPS < (steps_ + n) / GC_CHECK_STEPS;
                steps_ += n - 1;  // the loop counts one
                if (passed_check) gc_maybe();
                continue;
            }
        }
        if (!execute_instruction() || !dispatch_event()) {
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
