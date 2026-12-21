// Actor instructions and transactions (uFork core.rs effect_*, actor_commit,
// actor_abort; base §4.1 `actor` and `end`). The effects of an event
// accumulate in the effect quad attached to the event's Z field: a copy of
// the actor whose Z field holds the outbox of sent events.
#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"

namespace ufork {

Word Machine::txn_effect() const noexcept {
    return z(ep());
}

Result<void> Machine::effect_send(Word sponsor, Word target, Word msg) noexcept {
    if (!typeq(ACTOR_T, target)) return std::unexpected(E_NOT_CAP);
    const Word effect = txn_effect();
    const Word next = z(effect);
    const auto evt = new_event(sponsor, target, msg);
    if (!evt) return std::unexpected(evt.error());
    set_z(*evt, next);
    set_z(effect, *evt);
    return {};
}

Result<Word> Machine::effect_create(Word beh, Word state) noexcept {
    if (!typeq(INSTR_T, beh)) return std::unexpected(E_NOT_EXE);
    const auto actor = alloc(Quad{ACTOR_T, beh, state, UNDEF});
    if (!actor) return actor;
    return ptr_to_cap(*actor);
}

Result<void> Machine::effect_become(Word beh, Word state) noexcept {
    if (!typeq(INSTR_T, beh)) return std::unexpected(E_NOT_EXE);
    const Word effect = txn_effect();
    set_x(effect, beh);
    set_y(effect, state);
    return {};
}

Word Machine::actor_commit(Word me) noexcept {
    const Word e = ep();
    const Word effect = z(e);
    inject_events(z(effect));  // release the sent events
    set_z(effect, NIL);
    Quad txn = get(effect);
    txn[Z] = z(me);  // keep the inbox
    put(me, txn);
    set_z(e, UNDEF);
    release(effect);
    return UNDEF;  // no next instruction
}

Word Machine::actor_abort() noexcept {
    const Word e = ep();
    const Word effect = z(e);
    for (Word out = z(effect); out.is_ram();) {  // free the sent events
        const Word next = z(out);
        release(out);
        out = next;
    }
    set_z(e, UNDEF);
    release(effect);
    return UNDEF;
}

Word Machine::audit_abort(Error error, Word reason) noexcept {
    if (audit_fn_) {
        const Word e = ep();
        audit_fn_(Audit{error, reason, e.is_ram() ? event_target(e) : UNDEF, e});
    }
    return actor_abort();
}

Result<void> Machine::actor_op(Word imm) noexcept {
    if (!imm.is_fix()) return std::unexpected(E_BOUNDS);
    switch (static_cast<ActorOp>(imm.fix())) {
        case ActorOp::send: {
            const Word target = stack_pop();
            const Word msg = stack_pop();
            if (!target.is_cap()) return std::unexpected(E_NOT_CAP);
            return effect_send(event_sponsor(ep()), target, msg);
        }
        case ActorOp::post: {
            const Word target = stack_pop();
            const Word msg = stack_pop();
            const Word spn = stack_pop();
            if (!target.is_cap()) return std::unexpected(E_NOT_CAP);
            if (!typeq(SPONSOR_T, spn)) return std::unexpected(E_BOUNDS);
            return effect_send(spn, target, msg);
        }
        case ActorOp::create: {
            const Word beh = stack_pop();
            const Word state = stack_pop();
            const auto actor = effect_create(beh, state);
            if (!actor) return std::unexpected(actor.error());
            return stack_push(*actor);
        }
        case ActorOp::become: {
            const Word beh = stack_pop();
            const Word state = stack_pop();
            return effect_become(beh, state);
        }
        case ActorOp::self:
            return stack_push(event_target(ep()));
        default:
            return std::unexpected(E_BOUNDS);  // unknown actor op
    }
}

Result<Word> Machine::end_op(Word imm) noexcept {
    if (is_qualifier(imm, EndOp::abort)) return audit_abort(E_ABORT, stack_pop());
    if (is_qualifier(imm, EndOp::stop)) return std::unexpected(E_STOP);
    if (is_qualifier(imm, EndOp::commit)) return actor_commit(self_ptr());
    return std::unexpected(E_BOUNDS);  // unknown end op
}

}  // namespace ufork
