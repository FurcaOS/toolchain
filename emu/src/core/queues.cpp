// The event and continuation queues (uFork core.rs event_enqueue,
// inject_events, prepend_events, z_queue_*, cont_*). Events and
// continuations are linked through their Z fields.
#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

#include "ufork/core/machine.hpp"

namespace ufork {

void Machine::event_enqueue(Word ep) noexcept {
    set_z(ep, NIL);
    if (!e_first().is_ram()) {
        set_e_first(ep);
    } else {
        set_z(e_last(), ep);
    }
    set_e_last(ep);
}

Word Machine::z_queue_reverse(Word queue) noexcept {
    Word prev = NIL;
    for (Word ep = queue; ep.is_ram();) {
        const Word next = z(ep);
        set_z(ep, prev);
        prev = ep;
        ep = next;
    }
    return prev;
}

void Machine::inject_events(Word queue) noexcept {
    if (!queue.is_ram()) return;
    const Word reversed = z_queue_reverse(queue);
    if (!e_first().is_ram()) {
        set_e_first(reversed);
    } else {
        set_z(e_last(), reversed);
    }
    set_e_last(queue);
}

void Machine::prepend_events(Word queue) noexcept {
    if (!queue.is_ram()) return;
    const Word reversed = z_queue_reverse(queue);
    if (!e_first().is_ram()) {
        set_e_last(queue);
    } else {
        set_z(queue, e_first());
    }
    set_e_first(reversed);
}

void Machine::z_queue_put(Word holder, Word ep) noexcept {
    set_z(ep, z(holder));
    set_z(holder, ep);
}

void Machine::cont_enqueue(Word kp) noexcept {
    set_z(kp, NIL);
    if (!k_first().is_ram()) {
        set_k_first(kp);
    } else {
        set_z(k_last(), kp);
    }
    set_k_last(kp);
    if (native_) {
        Lead lead;
        lead.kp = kp;
        leads_.push_back(lead);
    }
}

Word Machine::cont_dequeue() noexcept {
    const Word kp = k_first();
    if (!kp.is_ram()) return UNDEF;
    const Word next = z(kp);
    set_k_first(next);
    if (!next.is_ram()) set_k_last(NIL);
    if (native_ && leads_.size() > 0) {
        const Lead& lead = leads_[0];
        ahead_ -= lead.left;  // of a transaction that was aborted
        for (std::size_t p = lead.path; p < lead.paths; ++p) {
            const std::uint8_t* costs = &path_costs_[lead.costs[p]];
            for (std::size_t i = p == lead.path ? lead.at : 0; i < costs[0]; ++i)
                ahead_quads_ -= costs[1 + i];
        }
        leads_.pop_front();
    }
    return kp;
}

void Machine::cont_rotate() noexcept {
    const Word kp = k_first();
    if (kp == k_last()) return;
    set_k_first(z(kp));
    set_z(kp, NIL);
    set_z(k_last(), kp);
    set_k_last(kp);
    if (native_) leads_.rotate();
}

void LeadQueue::push_back(const Lead& lead) {
    if (size_ == ring_.size()) {
        std::vector<Lead> larger(2 * ring_.size());
        for (std::size_t i = 0; i < size_; ++i)
            larger[i] = (*this)[i];
        ring_ = std::move(larger);
        head_ = 0;
    }
    ++size_;
    (*this)[size_ - 1] = lead;
}

void LeadQueue::pop_front() noexcept {
    head_ = (head_ + 1) & mask();
    --size_;
}

void LeadQueue::rotate() noexcept {
    ring_[(head_ + size_) & mask()] = ring_[head_];
    head_ = (head_ + 1) & mask();
}

}  // namespace ufork
