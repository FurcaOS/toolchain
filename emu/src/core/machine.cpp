#include "ufork/core/machine.hpp"

#include <algorithm>

namespace ufork {

namespace {
constexpr Quad UNDEF_QUAD{UNDEF, UNDEF, UNDEF, UNDEF};
}

Machine::Machine(const Config& config) : config_{config} {
    const auto reserved = reserved_rom();
    rom_.assign(reserved.begin(), reserved.end());
    ram_.assign(std::max<std::uint64_t>(config_.ram_init, RAM_BASE_OFS), UNDEF_QUAD);
    init_reserved_ram();
    if (config_.deterministic) clock_ = std::make_unique<VirtualClock>(*this);
    if (config_.jit != Jit::off && native_compiler_default != nullptr) {
        set_native_compiler(native_compiler_default(config_));
    }
}

Machine::~Machine() = default;

void Machine::init_reserved_ram() {
    ram_[MEMORY.ofs()] = Quad{Word::ram(RAM_BASE_OFS), NIL, fix(0), NIL};  // top, next, free, root
    ram_[DDEQUE.ofs()] = Quad{NIL, NIL, NIL, NIL};  // no events, no continuations
    for (std::int64_t key = 0; key < static_cast<std::int64_t>(DEVICE_MAX); ++key) {
        ram_[device_cap(key).ofs()] = Quad{ACTOR_T, fix(key), NIL, UNDEF};
    }
    ram_[QUOTA.ofs()] = Quad{fix(config_.quota_memory), fix(config_.quota_events),
                             fix(config_.quota_cycles), UNDEF};
    ram_[SPONSOR.ofs()] = Quad{SPONSOR_T, QUOTA, UNDEF, NIL};  // root sponsor, runnable
}

// --- Memory -----------------------------------------------------------------

Quad Machine::get(Word p) const noexcept {
    if (p.is_cap()) p = cap_to_ptr(p);
    if (p.is_rom()) {
        if (p.ofs() < rom_.size()) return rom_[p.ofs()];
    } else if (p.is_ram()) {
        if (p.ofs() < ram_top()) return ram_[p.ofs()];
    }
    record(E_BOUNDS);
    return UNDEF_QUAD;
}

void Machine::put(Word p, const Quad& q) noexcept {
    if (p.is_cap()) p = cap_to_ptr(p);
    if (p.is_ram() && p.ofs() < ram_top()) {
        ram_[p.ofs()] = q;
        return;
    }
    record(E_BOUNDS);
}

void Machine::set_field(Word p, Field f, Word v) noexcept {
    if (p.is_cap()) p = cap_to_ptr(p);
    if (p.is_ram() && p.ofs() < ram_top()) {
        ram_[p.ofs()][f] = v;
        return;
    }
    record(E_BOUNDS);
}

Raw Machine::ram_top() const noexcept {
    return ram_[MEMORY.ofs()][T].ofs();
}

Error Machine::rom_write(Raw base, std::span<const Quad> quads) {
    if (base > config_.rom_max || quads.size() > config_.rom_max - base) return E_NO_MEM;
    const Raw end = base + quads.size();
    if (end > rom_.size()) rom_.resize(end, UNDEF_QUAD);
    std::ranges::copy(quads, rom_.begin() + static_cast<std::ptrdiff_t>(base));
    drop_native();
    drop_decoded(base, end);
    return E_OK;
}

void Machine::rom_clear(Raw base, Raw count) {
    if (base >= rom_.size()) return;
    const Raw end = std::min<Raw>(base + count, rom_.size());
    std::fill(rom_.begin() + static_cast<std::ptrdiff_t>(base),
              rom_.begin() + static_cast<std::ptrdiff_t>(end), UNDEF_QUAD);
    drop_native();
    while (rom_.size() > ROM_BASE_OFS && rom_.back() == UNDEF_QUAD)
        rom_.pop_back();
    drop_decoded(base, end);
    if (decoded_.size() > rom_.size()) decoded_.resize(rom_.size());
}

// Drops the decoded instructions of ROM quads [base, end).
void Machine::drop_decoded(Raw base, Raw end) noexcept {
    for (Raw q = base; q < end && q < decoded_.size(); ++q)
        decoded_[q] = DecodedInstr{};
}

// --- Allocation -------------------------------------------------------------

std::optional<Word> Machine::reserve(const Quad& init) noexcept {
    Quad& memory = ram_[MEMORY.ofs()];
    Word ptr = memory[X];  // the head of the free list
    if (ptr.is_ram() && ptr.ofs() < ram_top() && ram_[ptr.ofs()][T] == FREE_T) {
        memory[Y] = fix(memory[Y].fix() - 1);  // one free quad fewer
        memory[X] = ram_[ptr.ofs()][Z];        // the rest of the free list
    } else {
        // Extend the top of memory, growing RAM if needed.
        const Raw top = ram_top();
        if (top + 1 > ram_.size()) {
            if (top + 1 > config_.ram_max) return std::nullopt;
            const Raw grown =
                std::min<Raw>(std::max<Raw>(ram_.size() * 2, top + 1), config_.ram_max);
            ram_.resize(grown, UNDEF_QUAD);
        }
        ptr = Word::ram(top);
        ram_[MEMORY.ofs()][T] = Word::ram(top + 1);
    }
    ram_[ptr.ofs()] = init;
    if (config_.move_ram_on_alloc) {
        std::vector<Quad> moved(ram_);
        ram_.swap(moved);
    }
    return ptr;
}

void Machine::release(Word p) noexcept {
    if (!p.is_ram() || p.ofs() < RAM_BASE_OFS || p.ofs() >= ram_top()) {
        record(E_BOUNDS);
        return;
    }
    if (ram_[p.ofs()][T] == FREE_T) return;  // already free; core.rs panics here
    if (ram_[p.ofs()][T] == PROXY_T) drop_proxy(p);
    Quad& memory = ram_[MEMORY.ofs()];
    ram_[p.ofs()] = Quad{FREE_T, UNDEF, UNDEF, memory[X]};
    memory[X] = p;
    memory[Y] = fix(memory[Y].fix() + 1);
}

std::int64_t Machine::free_count() const noexcept {
    return ram_[MEMORY.ofs()][Y].fix();
}

// --- Continuation and stack -------------------------------------------------

Result<Word> Machine::alloc(const Quad& init) noexcept {
    const Word sponsor = event_sponsor(ep());
    const Word limit = sponsor_memory(sponsor);
    const std::int64_t n = limit.is_fix() ? limit.fix() : 0;
    if (n <= 0) return std::unexpected(E_MEM_LIM);
    const auto p = reserve(init);
    if (!p) return std::unexpected(E_NO_MEM);
    set_sponsor_memory(sponsor, fix(n - 1));
    return *p;
}

Result<void> Machine::stack_push(Word v) noexcept {
    const auto p = cons(v, sp());
    if (!p) return std::unexpected(p.error());
    set_sp(*p);
    return {};
}

Word Machine::stack_pop() noexcept {
    const Word s = sp();
    if (!typeq(PAIR_T, s)) return UNDEF;  // underflow
    const Quad pair = get(s);
    set_sp(pair[Y]);
    return pair[X];
}

Word Machine::stack_peek() const noexcept {
    const Word s = sp();
    return typeq(PAIR_T, s) ? car(s) : UNDEF;
}

// --- Typed helpers ----------------------------------------------------------

bool Machine::typeq(Word type, Word value) const noexcept {
    if (type == FIXNUM_T) return value.is_fix();
    if (type == ACTOR_T || type == PROXY_T) return value.is_cap();
    if (value.is_ptr()) return get(value)[T] == type;
    return false;
}

Word Machine::car(Word pair) const noexcept {
    return typeq(PAIR_T, pair) ? x(pair) : UNDEF;
}

Word Machine::cdr(Word pair) const noexcept {
    return typeq(PAIR_T, pair) ? y(pair) : UNDEF;
}

}  // namespace ufork
