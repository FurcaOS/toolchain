// Running native code (emulator design §7.6): which code is hot, when native
// code may run, and what it has to leave behind for the interpreter.
#include "ufork/core/native.hpp"

#include <algorithm>

#include "ufork/core/machine.hpp"

namespace ufork {

namespace {

// An instruction that makes native code retreat this often, before it has
// executed much, is left to the interpreter.
constexpr std::uint16_t MAX_RETREATS = 200;
constexpr std::int64_t FEW_STEPS = 32;

// The free quads to add at a time when native code runs out of them.
constexpr Raw REFILL_QUADS = 1024;

// After these the next instruction is an entry point: it is reached by more
// than one way, or native code could not come from the one before. `at` is
// the offset of the instruction; one that goes back closes a loop.
bool ends_path(const Quad& q, Raw at) noexcept {
    if (q[T] != INSTR_T || !q[X].is_fix()) return true;
    if (q[Z].is_rom() && q[Z].ofs() <= at) return true;
    switch (static_cast<Op>(q[X].fix())) {
        case Op::jump:
        case Op::if_:
        case Op::sponsor:
        case Op::actor:
        case Op::dict:
        case Op::deque:
        case Op::end:
            return true;
        default:
            return false;
    }
}

}  // namespace

void Machine::set_native_compiler(std::unique_ptr<NativeCompiler> compiler) noexcept {
    if (config_.decoded_cache) native_ = std::move(compiler);
}

// ROM changes only when a file is loaded or unloaded, which is rare, and
// units may rest on constants of other files, so all native code goes. This
// is never called from native code.
void Machine::drop_native() noexcept {
    if (!native_) return;
    for (DecodedInstr& d : decoded_) {
        d.native = nullptr;
        d.entries = 0;
        d.retreats = 0;
        d.no_native = false;
    }
    native_->clear();
}

bool Machine::work_pending() const {
    return std::ranges::any_of(devices_, [](const auto& d) { return d && d->pending(); });
}

// The native code that starts at ROM quad `q`, compiled now if the quad is an
// entry point that has become hot.
const void* Machine::native_code(Raw q) noexcept {
    if (decoded_.size() < rom_.size()) {
        try {
            decoded_.resize(rom_.size());
        } catch (...) {
            return nullptr;
        }
    }
    DecodedInstr& d = decoded_[q];
    if (d.native != nullptr || !native_entry_ || d.no_native) return d.native;
    if (++d.entries < config_.jit_threshold) return nullptr;
    // The range of the file that holds the quad; tests load code without one.
    Raw first = 0;
    Raw end = rom_.size();
    const auto range = std::ranges::find_if(
        rom_ranges_, [q](const RomRange& r) { return q >= r.base && q - r.base < r.quads; });
    if (range != rom_ranges_.end()) {
        first = range->base;
        end = std::min<Raw>(range->base + range->quads, rom_.size());
    }
    try {
        NativeUnit unit = native_->compile(rom_, decoded_, q, first, end);
        if (unit.status == NativeUnit::Status::full) {
            drop_native();
            unit = native_->compile(rom_, decoded_, q, first, end);
        }
        d.native = unit.code;
        d.min_steps = unit.min_steps;
        d.no_native = unit.code == nullptr;
    } catch (...) {
        d.no_native = true;  // out of host memory: go on with the interpreter
    }
    return d.native;
}

std::int64_t Machine::run_native(std::int64_t limit, bool leave_early) noexcept {
    if (!native_ || trace_fn_) return 0;
    // One runnable continuation and no event: the scheduler has no choice,
    // and nothing that native code does changes that.
    const Word kp = k_first();
    if (!kp.is_ram() || kp != k_last() || e_first().is_ram()) return 0;
    const Quad k = get(kp);
    const Word ip = k[T];
    if (!ip.is_rom() || ip.ofs() >= rom_.size()) return 0;
    const bool skip = std::exchange(native_skip_, false);
    const void* code = skip ? nullptr : native_code(ip.ofs());
    // If the interpreter goes on: behind a quad without native code there may
    // be some again.
    native_entry_ = ends_path(rom_[ip.ofs()], ip.ofs()) ||
                    (ip.ofs() < decoded_.size() && decoded_[ip.ofs()].no_native);
    if (code == nullptr) return 0;
    const Word ep = k[Y];
    const Word sponsor = event_sponsor(ep);
    const Word cycles = sponsor_cycles(sponsor);
    const Word memory = sponsor_memory(sponsor);
    if (sponsor_signal(sponsor).is_fix() || !cycles.is_fix()) return 0;
    const std::int64_t budget = std::min(limit, cycles.fix());
    if (budget < decoded_[ip.ofs()].min_steps) return 0;

    NativeState s;
    s.ram = ram_.data();
    s.rom = rom_.data();
    s.ram_top = ram_top();
    s.rom_size = rom_.size();
    s.decoded = decoded_.data();
    s.budget = budget;
    s.leave = leave_early ? std::max<std::int64_t>(budget - GC_CHECK_STEPS, 0) : 0;
    s.memory = memory.is_fix() ? std::max<std::int64_t>(memory.fix(), 0) : 0;
    s.sp = k[X];
    s.free_first = ram_[MEMORY.ofs()][X];
    s.free_count = ram_[MEMORY.ofs()][Y];
    s.msg = event_message(ep);
    s.state = y(self_ptr());
    s.refill = &Machine::refill_from_native;
    s.machine = this;
    const std::int64_t memory_before = s.memory;
    native_->run(s, code);

    ram_[MEMORY.ofs()][X] = s.free_first;
    ram_[MEMORY.ofs()][Y] = s.free_count;
    set_ip(s.ip);
    set_sp(s.sp);
    const std::int64_t done = budget - s.budget;
    if (done > 0) set_sponsor_cycles(sponsor, fix(cycles.fix() - done));
    if (s.memory != memory_before) {
        set_sponsor_memory(sponsor, fix(memory.fix() - (memory_before - s.memory)));
    }
    instructions_ += done;
    native_instructions_ += done;
    native_entry_ = true;
    if (s.retreated != 0) {
        native_skip_ = true;
        if (s.retreated > 1) {
            DecodedInstr& culprit = decoded_[s.retreated];
            if (done < FEW_STEPS && ++culprit.retreats >= MAX_RETREATS) {
                culprit.native = nullptr;
                culprit.no_native = true;
            }
            // Have the unit compiled again, now without that instruction.
            if (culprit.no_native) {
                DecodedInstr& unit = decoded_[s.ip.ofs()];
                unit.native = nullptr;
                unit.entries = config_.jit_threshold;
            }
        }
        if (done == 0) {  // the interpreter goes on in this step
            native_skip_ = false;
            native_entry_ = ends_path(rom_[s.ip.ofs()], s.ip.ofs());
        }
    }
    return done;
}

// Adds quads from the top of RAM to the free list until it has `quads`.
bool Machine::grow_free_list(Raw quads) noexcept {
    const auto have = static_cast<Raw>(std::max<std::int64_t>(free_count(), 0));
    if (have >= quads) return true;
    const Raw top = ram_top();
    const auto room = static_cast<Raw>(config_.ram_max) - std::min<Raw>(top, config_.ram_max);
    const Raw need = quads - have;
    if (need > room) return false;
    // In small steps when RAM is small, so that the collector is not misled
    // by quads that were never used.
    const Raw step = config_.move_ram_on_alloc ? need : std::min<Raw>(REFILL_QUADS, top / 16);
    const Raw add = std::min(std::max(need, step), room);
    if (top + add > ram_.size()) {
        const Raw grown = std::min<Raw>(std::max<Raw>(ram_.size() * 2, top + add), config_.ram_max);
        ram_.resize(grown, Quad{UNDEF, UNDEF, UNDEF, UNDEF});
    }
    Quad& memory = ram_[MEMORY.ofs()];
    for (Raw o = top + add; o-- > top;) {
        ram_[o] = Quad{FREE_T, UNDEF, UNDEF, memory[X]};
        memory[X] = Word::ram(o);
    }
    memory[T] = Word::ram(top + add);
    memory[Y] = fix(static_cast<std::int64_t>(have + add));
    if (config_.move_ram_on_alloc) {
        std::vector<Quad> moved(ram_);
        ram_.swap(moved);
    }
    return true;
}

bool Machine::refill_from_native(NativeState* s, std::uint64_t quads) noexcept {
    Machine& m = *static_cast<Machine*>(s->machine);
    m.ram_[MEMORY.ofs()][X] = s->free_first;
    m.ram_[MEMORY.ofs()][Y] = s->free_count;
    const bool ok = m.grow_free_list(quads);
    s->ram = m.ram_.data();
    s->ram_top = m.ram_top();
    s->free_first = m.ram_[MEMORY.ofs()][X];
    s->free_count = m.ram_[MEMORY.ofs()][Y];
    return ok;
}

}  // namespace ufork
