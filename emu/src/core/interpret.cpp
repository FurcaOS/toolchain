// The instructions (base §4.1), ported from uFork core.rs perform_op.
#include <cstdint>

#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"

namespace ufork {

Result<void> Machine::count_cpu_cycles(std::int64_t cost) noexcept {
    const Word sponsor = event_sponsor(ep());
    const Word limit = sponsor_cycles(sponsor);
    const std::int64_t n = limit.is_fix() ? limit.fix() : 0;
    if (cost > n) return std::unexpected(E_CPU_LIM);
    set_sponsor_cycles(sponsor, fix(n - cost));
    return {};
}

Result<void> Machine::perform_op(Word ip) noexcept {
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
        default:
            return std::unexpected(E_BOUNDS);  // filled in by the following task groups
    }
}

}  // namespace ufork
