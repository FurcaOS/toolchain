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
    if (cache_state_ == CacheState::asked) cache_state_ = CacheState::dropped;
    if (ahead_ == 0) path_costs_.clear();  // no turn needs them any more
}

void Machine::set_native_cache(std::unique_ptr<NativeCache> cache) noexcept {
    cache_ = std::move(cache);
    cache_state_ = CacheState::unasked;
}

// Asks the cache for native code, before anything is compiled. The loader is
// then done with everything that the program needs at its start.
void Machine::look_up_native() noexcept {
    cache_state_ = CacheState::asked;
    try {
        cache_->load(rom_, rom_ranges_, [this](const NativeSnapshot& s) { return take_native(s); });
    } catch (...) {
        return;  // out of host memory: compile as without a cache
    }
}

// Makes the native code of `s` that of this machine, all of it or nothing.
bool Machine::take_native(const NativeSnapshot& s) {
    const NativeEntry* before = nullptr;
    for (const NativeEntry& e : s.entries) {
        const bool unit = e.code != 0;
        if (e.quad >= rom_.size() || (before != nullptr && e.quad <= before->quad)) return false;
        if (e.no_native > 1 || (unit && e.no_native != 0)) return false;
        if (e.code >= s.code.size() && unit) return false;
        if (unit ? e.min_steps == 0 || e.min_steps > NATIVE_PATH_STEPS : e.min_steps != 0) {
            return false;
        }
        before = &e;
    }
    if (decoded_.size() < rom_.size()) decoded_.resize(rom_.size());
    path_costs_.assign(s.costs.begin(), s.costs.end());
    const void* base = native_->take_over(s.code);
    if (base == nullptr) {
        path_costs_.clear();
        return false;
    }
    for (const NativeEntry& e : s.entries) {
        DecodedInstr& d = decoded_[e.quad];
        if (e.code != 0) d.native = static_cast<const std::uint32_t*>(base) + e.code;
        d.min_steps = e.min_steps;
        d.retreats = e.retreats;
        d.no_native = e.no_native != 0;
    }
    return true;
}

void Machine::save_native_code() noexcept {
    if (!native_ || !cache_ || cache_state_ != CacheState::asked) return;
    try {
        const std::span<const std::uint32_t> code = native_->code();
        std::vector<NativeEntry> entries;
        for (std::size_t q = 0; q < decoded_.size(); ++q) {
            const DecodedInstr& d = decoded_[q];
            if (d.native == nullptr && !d.no_native && d.retreats == 0) continue;
            NativeEntry e{.quad = static_cast<std::uint32_t>(q)};
            if (d.native != nullptr) {
                e.code = static_cast<std::uint32_t>(static_cast<const std::uint32_t*>(d.native) -
                                                    code.data());
                e.min_steps = d.min_steps;
            }
            e.retreats = d.retreats;
            e.no_native = d.no_native ? 1 : 0;
            entries.push_back(e);
        }
        cache_->save(rom_, rom_ranges_, {.code = code, .entries = entries, .costs = path_costs_});
    } catch (...) {
        return;  // out of host memory: the cache stays as it is
    }
}

bool Machine::work_pending() const {
    return std::ranges::any_of(devices_, [](const auto& d) { return d && d->pending(); });
}

// The native code that starts at ROM quad `q`, compiled now if the quad is an
// entry point that has become hot.
const void* Machine::native_code(Raw q, bool entry) noexcept {
    if (decoded_.size() < rom_.size()) {
        try {
            decoded_.resize(rom_.size());
        } catch (...) {
            return nullptr;
        }
    }
    if (entry && cache_ && cache_state_ == CacheState::unasked) look_up_native();
    DecodedInstr& d = decoded_[q];
    if (d.native != nullptr || !entry || d.no_native) return d.native;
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
        NativeUnit unit = native_->compile(rom_, decoded_, q, first, end, path_costs_);
        if (unit.status == NativeUnit::Status::full) {
            drop_native();
            unit = native_->compile(rom_, decoded_, q, first, end, path_costs_);
        }
        d.native = unit.code;
        d.min_steps = unit.min_steps;
        d.no_native = unit.code == nullptr;
    } catch (...) {
        d.no_native = true;  // out of host memory: go on with the interpreter
    }
    return d.native;
}

// The native code for the instruction of the current continuation, if there is
// any and it may run now.
const void* Machine::current_native_code() noexcept {
    if (trace_fn_) return nullptr;
    const Quad k = get(k_first());
    const Word ip = k[T];
    if (!ip.is_rom() || ip.ofs() >= rom_.size()) return nullptr;
    Lead& lead = leads_[0];
    const bool skip = std::exchange(lead.skip, false);
    const void* code = skip ? nullptr : native_code(ip.ofs(), lead.entry);
    if (code == nullptr) {
        // The interpreter goes on: behind a quad without native code there may
        // be some again.
        lead.entry = ends_path(rom_[ip.ofs()], ip.ofs()) ||
                     (ip.ofs() < decoded_.size() && decoded_[ip.ofs()].no_native);
        return nullptr;
    }
    return sponsor_signal(event_sponsor(k[Y])).is_fix() ? nullptr : code;
}

NativeState Machine::native_state(const Quad& k) noexcept {
    NativeState s;
    s.ram = ram_.data();
    s.rom = rom_.data();
    s.ram_top = ram_top();
    s.rom_size = rom_.size();
    s.decoded = decoded_.data();
    s.ip = k[T];
    s.sp = k[X];
    s.free_first = ram_[MEMORY.ofs()][X];
    s.free_count = ram_[MEMORY.ofs()][Y];
    s.msg = event_message(k[Y]);
    s.state = y(self_ptr());
    s.refill = &Machine::refill_from_native;
    s.machine = this;
    return s;
}

void Machine::native_done(const NativeState& s) noexcept {
    ram_[MEMORY.ofs()][X] = s.free_first;
    ram_[MEMORY.ofs()][Y] = s.free_count;
    set_ip(s.ip);
    set_sp(s.sp);
}

// Native code retreated after `done` instructions: the next one is the
// interpreter's.
void Machine::note_retreat(const NativeState& s, std::int64_t done) noexcept {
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
    Lead& lead = leads_[0];
    lead.skip = done > 0;
    // Otherwise the interpreter goes on in this step.
    if (done == 0) lead.entry = ends_path(rom_[s.ip.ofs()], s.ip.ofs());
}

std::int64_t Machine::run_native(std::int64_t limit, bool leave_early) noexcept {
    if (!native_ || !k_first().is_ram() || k_first() != k_last() || e_first().is_ram()) return 0;
    const void* code = current_native_code();
    return code == nullptr ? 0 : run_native(code, limit, leave_early);
}

std::int64_t Machine::run_native(const void* code, std::int64_t limit, bool leave_early) noexcept {
    const Quad k = get(k_first());
    const Raw q = k[T].ofs();
    const Word sponsor = event_sponsor(k[Y]);
    const Word cycles = sponsor_cycles(sponsor);
    const Word memory = sponsor_memory(sponsor);
    leads_[0].entry = ends_path(rom_[q], q) || (q < decoded_.size() && decoded_[q].no_native);
    if (!cycles.is_fix()) return 0;
    const std::int64_t budget = std::min(limit, cycles.fix());
    if (budget < decoded_[q].min_steps) return 0;

    NativeState s = native_state(k);
    s.budget = budget;
    s.leave = leave_early ? std::max<std::int64_t>(budget - GC_CHECK_STEPS, 0) : 0;
    s.memory = memory.is_fix() ? std::max<std::int64_t>(memory.fix(), 0) : 0;
    const std::int64_t memory_before = s.memory;
    native_->run(s, code);
    native_done(s);
    const std::int64_t done = budget - s.budget;
    if (done > 0) set_sponsor_cycles(sponsor, fix(cycles.fix() - done));
    if (s.memory != memory_before) {
        set_sponsor_memory(sponsor, fix(memory.fix() - (memory_before - s.memory)));
    }
    instructions_ += done;
    native_instructions_ += done;
    leads_[0].entry = true;
    if (s.retreated != 0) note_retreat(s, done);
    return done;
}

// The most quads that handlers may be ahead.
Raw Machine::ahead_limit() const noexcept {
    return config_.ram_max / 8;
}

// Lets the current continuation run ahead of its turns, because others are
// runnable or events wait. Nothing is charged or counted before the turn of
// each instruction (take_turn). False if it did not.
bool Machine::run_ahead() noexcept {
    const void* code = current_native_code();
    if (code == nullptr) return false;
    const Quad k = get(k_first());
    const Raw q = k[T].ofs();
    Lead& lead = leads_[0];
    lead.entry = ends_path(rom_[q], q) || (q < decoded_.size() && decoded_[q].no_native);
    if (static_cast<Raw>(ahead_quads_) >= ahead_limit()) return false;
    // Tests put continuations there by hand, or break the queue.
    if (leads_.size() == 0 || lead.kp != k_first()) return false;

    constexpr std::int64_t PLENTY = std::int64_t{1} << 32;  // of memory: the turns check it
    const auto most = static_cast<std::int64_t>(config_.jit_lead);
    if (most < decoded_[q].min_steps) return false;
    lead.sponsor = event_sponsor(k[Y]);
    lead.path = 0;
    lead.paths = 0;
    lead.at = 0;
    NativeState s = native_state(k);
    s.leave = PLENTY;  // at the end of every path
    while (lead.paths < Lead::PATHS) {
        const std::int64_t budget = most - lead.left;
        if (budget < decoded_[s.ip.ofs()].min_steps) break;
        s.budget = budget;
        s.memory = PLENTY;
        native_->run(s, code);
        const std::int64_t done = budget - s.budget;
        if (s.retreated != 0) {
            // A limit of the lead is no reason to interpret what comes.
            if (s.retreated > 1 || lead.left == 0) note_retreat(s, lead.left);
            break;
        }
        lead.costs[lead.paths++] = static_cast<std::uint32_t>(s.costs);
        lead.left += static_cast<std::uint32_t>(done);
        ahead_ += done;
        ahead_quads_ += PLENTY - s.memory;
        lead.entry = true;
        if (static_cast<Raw>(ahead_quads_) >= ahead_limit()) break;
        if (lead.paths == Lead::PATHS || !s.ip.is_rom()) break;
        code = native_code(s.ip.ofs(), true);
        if (code == nullptr) break;
        s.decoded = decoded_.data();
    }
    native_done(s);
    return lead.left > 0;
}

// Adds quads from the top of RAM to the free list until it has `quads`, unless
// RAM would exceed `limit`.
bool Machine::grow_free_list(Raw quads, Raw limit) noexcept {
    const auto have = static_cast<Raw>(std::max<std::int64_t>(free_count(), 0));
    if (have >= quads) return true;
    const Raw top = ram_top();
    const Raw room = limit - std::min(top, limit);
    const Raw need = quads - have;
    if (need > room) return false;
    // In small steps when RAM is small, so that the collector is not misled
    // by quads that were never used.
    const Raw step = config_.move_ram_on_alloc ? need : std::min<Raw>(REFILL_QUADS, top / 16);
    const Raw add = std::min(std::max(need, step), room);
    if (top + add > ram_.size()) {
        const Raw grown = std::min<Raw>(std::max<Raw>(ram_.size() * 2, top + add), limit);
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
    // Ahead of the turns, what native code takes does not count toward the
    // maximum of RAM.
    const bool ahead = m.k_first() != m.k_last() || m.e_first().is_ram();
    const bool ok = m.grow_free_list(quads, m.config_.ram_max + (ahead ? m.ahead_limit() : 0));
    s->ram = m.ram_.data();
    s->ram_top = m.ram_top();
    s->free_first = m.ram_[MEMORY.ofs()][X];
    s->free_count = m.ram_[MEMORY.ofs()][Y];
    return ok;
}

}  // namespace ufork
