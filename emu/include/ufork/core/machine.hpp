// A uFork machine with 64-bit words (emulator design §3.4, §4, §7, §8).
//
// The algorithms port uFork's vm/rs/src/core.rs function by function: the
// reserved RAM, the queues and the sponsor quads keep its shapes, so that
// its tests carry over. Quads are read and written by value, never through
// references, because RAM is a growable vector.
#pragma once

#include <array>
#include <cstdint>
#include <expected>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <utility>
#include <vector>

#include "ufork/core/clock.hpp"
#include "ufork/core/config.hpp"
#include "ufork/core/device.hpp"
#include "ufork/core/instr.hpp"
#include "ufork/core/native.hpp"
#include "ufork/error.hpp"
#include "ufork/word.hpp"

namespace ufork {

// The reserved RAM (uFork core.rs).
inline constexpr Word MEMORY = Word::ram(0x0);
inline constexpr Word DDEQUE = Word::ram(0x1);
inline constexpr Word QUOTA = Word::ram(0xE);
inline constexpr Word SPONSOR = Word::ram(0xF);
inline constexpr Raw RAM_BASE_OFS = 0x10;
inline constexpr std::size_t DEVICE_MAX = 12;  // device keys 0 to 11

// The capability of the device with `key`: the actors at RAM offsets 2 to 13.
[[nodiscard]] constexpr Word device_cap(std::int64_t key) noexcept {
    return Word::cap(static_cast<Raw>(2 + key));
}

using Signal = Word;

// A sponsor's signal: #?, a fixnum error, or a control event.
template <typename T>
using Result = std::expected<T, Error>;

// An aborted transaction: `end abort` with its reason, or an error that is
// not recoverable with the error as a fixnum.
struct Audit {
    Error error = E_OK;
    Word reason = UNDEF;
    Word actor = UNDEF;  // the capability of the event's target
    Word event = UNDEF;  // valid only during the call
};
using AuditFn = std::function<void(const Audit&)>;

// Called before each instruction with its address and the stack.
using TraceFn = std::function<void(Word ip, Word sp)>;

// The errors that suspend an event instead of aborting it (core.rs).
[[nodiscard]] bool is_recoverable(Error e) noexcept;

// Why run_loop returned.
enum class Stop { idle, limit, error };

// The ROM range of a loaded file, which the collector marks when a word of
// RAM points into it (addendum A §10.2). `id` is the loader's name for it.
struct RomRange {
    Raw base = 0;
    Raw quads = 0;
    std::size_t id = 0;
};

// How far a runnable continuation is ahead of its turns (emulator design
// §7.6), and what native code has to know about its next instruction. One
// goes with each entry of the continuation queue.
struct Lead {
    static constexpr std::size_t PATHS = 8;
    Word kp = UNDEF;                           // the continuation
    Word sponsor = UNDEF;                      // of its event, if `left` > 0
    std::array<std::uint32_t, PATHS> costs{};  // of each path, in path_costs_
    std::uint32_t left = 0;                    // instructions executed ahead
    std::uint8_t paths = 0;
    std::uint8_t path = 0;  // the path and instruction of the next turn
    std::uint8_t at = 0;
    bool entry = true;  // the next instruction is an entry point
    bool skip = false;  // interpret the next instruction in any case
};

// The leads in the order of the continuation queue.
class LeadQueue {
public:
    [[nodiscard]] std::size_t size() const noexcept { return size_; }
    [[nodiscard]] Lead& operator[](std::size_t i) noexcept { return ring_[(head_ + i) & mask()]; }
    [[nodiscard]] const Lead& operator[](std::size_t i) const noexcept {
        return ring_[(head_ + i) & mask()];
    }
    void push_back(const Lead& lead);
    void pop_front() noexcept;
    // Moves the first to the end.
    void rotate() noexcept;

private:
    [[nodiscard]] std::size_t mask() const noexcept { return ring_.size() - 1; }
    std::vector<Lead> ring_ = std::vector<Lead>(8);  // a power of two
    std::size_t head_ = 0;
    std::size_t size_ = 0;
};

class Machine {
public:
    explicit Machine(const Config& config = Config{});
    Machine(const Machine&) = delete;
    Machine& operator=(const Machine&) = delete;
    Machine(Machine&&) = delete;
    Machine& operator=(Machine&&) = delete;
    ~Machine();

    [[nodiscard]] const Config& config() const noexcept { return config_; }

    // --- Memory ------------------------------------------------------------

    // The quad at a ROM or RAM pointer; a capability is read as the RAM
    // pointer it opens. A bad pointer or offset yields a quad of #? and
    // records E_BOUNDS (see fault()).
    [[nodiscard]] Quad get(Word p) const noexcept;
    // Writes a RAM quad; anything else records E_BOUNDS.
    void put(Word p, const Quad& q) noexcept;

    [[nodiscard]] Word t(Word p) const noexcept { return get(p)[T]; }
    [[nodiscard]] Word x(Word p) const noexcept { return get(p)[X]; }
    [[nodiscard]] Word y(Word p) const noexcept { return get(p)[Y]; }
    [[nodiscard]] Word z(Word p) const noexcept { return get(p)[Z]; }
    void set_t(Word p, Word v) noexcept { set_field(p, T, v); }
    void set_x(Word p, Word v) noexcept { set_field(p, X, v); }
    void set_y(Word p, Word v) noexcept { set_field(p, Y, v); }
    void set_z(Word p, Word v) noexcept { set_field(p, Z, v); }

    // The first error that an access recorded since clear_fault().
    [[nodiscard]] Error fault() const noexcept { return fault_; }
    void clear_fault() noexcept { fault_ = E_OK; }

    [[nodiscard]] Raw rom_size() const noexcept { return rom_.size(); }
    [[nodiscard]] Raw ram_size() const noexcept { return ram_.size(); }
    [[nodiscard]] Raw ram_top() const noexcept;  // the first RAM offset never allocated
    [[nodiscard]] std::span<const Quad> rom() const noexcept { return rom_; }
    [[nodiscard]] std::span<const Quad> ram() const noexcept { return ram_; }

    // Loaders write ROM through these, never instructions. Writing past the
    // end grows ROM up to rom_max; E_NO_MEM if it would exceed it.
    [[nodiscard]] Error rom_write(Raw base, std::span<const Quad> quads);
    // Returns a range of ROM to the state of never-written quads. Both drop
    // the decoded instructions of the range.
    void rom_clear(Raw base, Raw count);
    // Whether the cache holds the decoded instruction of ROM quad `q`.
    [[nodiscard]] bool decoded_at(Raw q) const noexcept {
        return q < decoded_.size() && decoded_[q].valid;
    }

    // --- Allocation ----------------------------------------------------------

    // A quad from the free list or the top of RAM, growing RAM up to
    // ram_max; E_NO_MEM beyond. Not charged to a sponsor.
    [[nodiscard]] std::optional<Word> reserve(const Quad& init) noexcept;
    // Returns a quad to the free list.
    void release(Word p) noexcept;
    [[nodiscard]] std::int64_t free_count() const noexcept;

    // --- Typed helpers (core.rs) --------------------------------------------

    [[nodiscard]] bool typeq(Word type, Word value) const noexcept;
    [[nodiscard]] Word car(Word pair) const noexcept;
    [[nodiscard]] Word cdr(Word pair) const noexcept;
    // --- Continuation and stack (core.rs), for the interpreter and tests ----

    [[nodiscard]] Word e_first() const noexcept { return x_ddeque(T); }
    [[nodiscard]] Word e_last() const noexcept { return x_ddeque(X); }
    [[nodiscard]] Word k_first() const noexcept { return x_ddeque(Y); }
    [[nodiscard]] Word k_last() const noexcept { return x_ddeque(Z); }
    void set_e_first(Word p) noexcept { ram_[DDEQUE.ofs()][T] = p; }
    void set_e_last(Word p) noexcept { ram_[DDEQUE.ofs()][X] = p; }
    void set_k_first(Word p) noexcept { ram_[DDEQUE.ofs()][Y] = p; }
    void set_k_last(Word p) noexcept { ram_[DDEQUE.ofs()][Z] = p; }

    // The current continuation, at the head of the continuation queue, and
    // its instruction, stack and event pointers.
    [[nodiscard]] Word kp() const noexcept { return k_first(); }
    [[nodiscard]] Word ip() const noexcept { return t(kp()); }
    [[nodiscard]] Word sp() const noexcept { return x(kp()); }
    [[nodiscard]] Word ep() const noexcept { return y(kp()); }
    void set_ip(Word v) noexcept { set_t(kp(), v); }
    void set_sp(Word v) noexcept { set_x(kp(), v); }
    void set_ep(Word v) noexcept { set_y(kp(), v); }

    [[nodiscard]] Word event_sponsor(Word ep) const noexcept { return t(ep); }
    [[nodiscard]] Word event_target(Word ep) const noexcept { return x(ep); }
    [[nodiscard]] Word event_message(Word ep) const noexcept { return y(ep); }

    // A quad charged to the memory quota of the current event's sponsor:
    // E_MEM_LIM when the quota is spent, E_NO_MEM when RAM is full.
    [[nodiscard]] Result<Word> alloc(const Quad& init) noexcept;
    [[nodiscard]] Result<Word> cons(Word car, Word cdr) noexcept {
        return alloc(Quad{PAIR_T, car, cdr, UNDEF});
    }
    [[nodiscard]] Result<void> stack_push(Word v) noexcept;
    Word stack_pop() noexcept;  // #? on underflow
    [[nodiscard]] Word stack_peek() const noexcept;

    // Sponsor quotas and signal (core.rs).
    [[nodiscard]] Word sponsor_memory(Word s) const noexcept { return t(x(s)); }
    [[nodiscard]] Word sponsor_events(Word s) const noexcept { return x(x(s)); }
    [[nodiscard]] Word sponsor_cycles(Word s) const noexcept { return y(x(s)); }
    [[nodiscard]] Word sponsor_signal(Word s) const noexcept { return y(s); }
    void set_sponsor_memory(Word s, Word n) noexcept { set_t(x(s), n); }
    void set_sponsor_events(Word s, Word n) noexcept { set_x(x(s), n); }
    void set_sponsor_cycles(Word s, Word n) noexcept { set_y(x(s), n); }
    void set_sponsor_signal(Word s, Word sig) noexcept { set_y(s, sig); }

    // --- Queues (queues.cpp) ------------------------------------------------

    void event_enqueue(Word ep) noexcept;             // at the back of the event queue
    void inject_events(Word queue) noexcept;          // a reversed Z-list, at the back
    void prepend_events(Word queue) noexcept;         // a reversed Z-list, at the front
    void z_queue_put(Word holder, Word ep) noexcept;  // onto a holder's Z-list
    void cont_enqueue(Word kp) noexcept;
    Word cont_dequeue() noexcept;  // #? when empty
    void cont_rotate() noexcept;   // the first to the end

    // --- Sponsors (sponsor.cpp) ---------------------------------------------

    [[nodiscard]] Result<Word> new_sponsor() noexcept;
    [[nodiscard]] Result<Word> new_event(Word sponsor, Word target, Word msg) noexcept;
    [[nodiscard]] Result<void> reclaim_sponsor(Word ctl, Word per) noexcept;
    void resume_sponsor(Word sponsor, Word signal) noexcept;
    // Records a recoverable error in the sponsor's signal; true when that
    // released the sponsor's control event, false for the root sponsor.
    bool report_error(Word sponsor, Error error) noexcept;
    // Charges one event to the sponsor's event quota (core.rs process_event).
    [[nodiscard]] Result<void> charge_event(Word sponsor) noexcept;

    // --- Scheduler (scheduler.cpp) ---------------------------------------------

    // Runs until both queues are empty (signal E_OK), the root sponsor
    // signals an error (a fixnum), or `limit` steps when limit > 0 (#?).
    // Under Refill::always the root sponsor's quotas are refilled first.
    Signal run_loop(std::int64_t limit = 0) noexcept;
    void refill_root() noexcept;
    // Why the last run_loop returned, and after how many steps.
    [[nodiscard]] Stop last_stop() const noexcept { return stop_; }
    [[nodiscard]] std::int64_t last_steps() const noexcept { return steps_; }
    // The instructions executed since the machine was made.
    [[nodiscard]] std::int64_t instructions() const noexcept { return instructions_; }

    // The host clock; a RealClock unless replaced.
    [[nodiscard]] HostClock& clock() const noexcept { return *clock_; }
    void set_clock(std::unique_ptr<HostClock> clock) noexcept { clock_ = std::move(clock); }

    // One instruction of the continuation at the head of the queue; an
    // error only when the root sponsor must signal the host.
    [[nodiscard]] Result<void> execute_instruction() noexcept;
    // One event from the head of the event queue; the same error rule.
    [[nodiscard]] Result<void> dispatch_event() noexcept;
    [[nodiscard]] bool is_device(Word target) const noexcept;

    // --- Devices (device.cpp) -------------------------------------------------

    // Installs the device for `key` (0 to 11), before a program is loaded.
    void install_device(std::int64_t key, std::unique_ptr<Device> device);
    [[nodiscard]] Device* device(std::int64_t key) const noexcept;
    // Whether `key` names an installed device, or a dynamic device that an
    // installed device serves (the host device, key 11).
    [[nodiscard]] bool has_device(std::int64_t key) const;
    // The keys of has_device, ascending.
    [[nodiscard]] std::vector<std::int64_t> device_keys() const;
    // A capability for the device `key`, for a boot message: the device
    // itself, or a proxy of the device that serves it.
    [[nodiscard]] std::expected<Word, Error> grant_device(std::int64_t key);
    [[nodiscard]] std::optional<std::int64_t> device_id(Word w) const noexcept;
    // Lets the devices whose host work is due deliver it; with `wait`, first
    // waits on the host clock for the earliest wakeup. False when no device
    // has pending work.
    bool poll_devices(bool wait = true);
    // While busy, the run loop polls due devices every this many steps.
    static constexpr std::int64_t BUSY_POLL_STEPS = 256;
    // How often run_loop checks, between instructions, whether to collect.
    static constexpr std::int64_t GC_CHECK_STEPS = 256;

    // --- Garbage collector (gc.cpp) -------------------------------------------

    // A full collection; only between instructions.
    void gc_collect() noexcept;
    // Collects when the free quads fall below 1/gc_free_divisor of used RAM
    // and RAM has grown since the last collection or, near ram_max, half of
    // what the last collection left is used.
    void gc_maybe() noexcept;
    [[nodiscard]] std::int64_t gc_count() const noexcept { return gc_count_; }
    // The ranges to mark, sorted by base and disjoint; clears the marks.
    void set_rom_ranges(std::vector<RomRange> ranges);
    // Called at the end of each collection, after the sweep: the loader
    // unloads the files that are not marked there.
    void set_after_gc(std::function<void()> fn) { after_gc_ = std::move(fn); }
    [[nodiscard]] const std::vector<RomRange>& rom_ranges() const noexcept { return rom_ranges_; }
    // For each range, after a collection: 1 if a word of RAM, or a word that
    // a device holds, points into it.
    [[nodiscard]] const std::vector<std::uint8_t>& rom_marks() const noexcept { return rom_marks_; }

    // --- Native code (native.cpp) ---------------------------------------------

    // Lets `compiler` translate hot ROM code; before the machine runs. Without
    // the decoded-instruction cache it is not used.
    // Not while continuations are runnable.
    void set_native_compiler(std::unique_ptr<NativeCompiler> compiler) noexcept;
    [[nodiscard]] const NativeCompiler* native_compiler() const noexcept { return native_.get(); }
    // Lets the machine begin with the native code of an earlier one; before it
    // runs. Without a native compiler the cache is not used.
    void set_native_cache(std::unique_ptr<NativeCache> cache) noexcept;
    [[nodiscard]] const NativeCache* native_cache() const noexcept { return cache_.get(); }
    // Offers the native code to the cache; after the run. Does nothing if the
    // cache was not asked, or if native code was dropped since.
    void save_native_code() noexcept;
    // The instructions that native code executed, a part of instructions().
    [[nodiscard]] std::int64_t native_instructions() const noexcept { return native_instructions_; }
    // Runs native code for the current continuation if there is any at its
    // instruction, for at most `limit` instructions; returns how many it
    // executed. With `leave_early`, it returns at the first boundary after
    // GC_CHECK_STEPS instructions.
    [[nodiscard]] std::int64_t run_native(std::int64_t limit, bool leave_early) noexcept;
    // The instructions that handlers executed ahead of their turns, all or
    // those of the `i`th runnable continuation. When run_loop has stopped at
    // its limit, the counters and quotas are exact, but the instruction and
    // stack of such a continuation are those behind its lead.
    [[nodiscard]] std::int64_t ahead() const noexcept { return ahead_; }
    [[nodiscard]] std::int64_t ahead(std::size_t i) const noexcept {
        return i < leads_.size() ? leads_[i].left : 0;
    }
    // The most instructions between two boundaries of native code.
    static constexpr std::int64_t NATIVE_PATH_STEPS = 64;

    // --- Transactions (actor.cpp) ---------------------------------------------

    void set_audit_fn(AuditFn fn) { audit_fn_ = std::move(fn); }
    // Before the machine first runs: it does not see what is already ahead.
    void set_trace_fn(TraceFn fn) { trace_fn_ = std::move(fn); }

    // --- Interpreter (interpret.cpp) -----------------------------------------

    // Executes the instruction at `ip` for the current continuation, charging
    // one cycle and updating its instruction pointer (core.rs perform_op).
    [[nodiscard]] Result<void> perform_op(Word ip) noexcept;

    [[nodiscard]] static constexpr Word ptr_to_cap(Word ptr) noexcept {
        return Word{ptr.raw | OPQ_RAW};
    }
    [[nodiscard]] static constexpr Word cap_to_ptr(Word cap) noexcept {
        return Word{cap.raw & ~OPQ_RAW};
    }

private:
    void set_field(Word p, Field f, Word v) noexcept;
    [[nodiscard]] const void* native_code(Raw q, bool entry) noexcept;
    [[nodiscard]] const void* current_native_code() noexcept;
    [[nodiscard]] std::int64_t run_native(const void* code, std::int64_t limit,
                                          bool leave_early) noexcept;
    [[nodiscard]] bool run_ahead() noexcept;
    [[nodiscard]] struct NativeState native_state(const Quad& k) noexcept;
    void native_done(const struct NativeState& s) noexcept;
    void note_retreat(const struct NativeState& s, std::int64_t done) noexcept;
    [[nodiscard]] Result<void> take_turn() noexcept;
    [[nodiscard]] std::int64_t take_turns(std::int64_t most) noexcept;
    [[nodiscard]] Result<void> abort_turn(Word kp, Word target, Word sponsor, Error e) noexcept;
    void suspend_turn(Word kp, Word target, Word signal) noexcept;
    void drop_native() noexcept;
    void look_up_native() noexcept;
    [[nodiscard]] bool take_native(const NativeSnapshot& s);
    [[nodiscard]] bool grow_free_list(Raw quads, Raw limit) noexcept;
    // The most quads of RAM: those used ahead of their turn do not count.
    [[nodiscard]] Raw ram_limit() const noexcept {
        return config_.ram_max + static_cast<Raw>(ahead_quads_);
    }
    [[nodiscard]] Raw ahead_limit() const noexcept;
    static bool refill_from_native(NativeState* state, std::uint64_t quads) noexcept;
    [[nodiscard]] bool work_pending() const;
    [[nodiscard]] Word x_ddeque(Field f) const noexcept { return ram_[DDEQUE.ofs()][f]; }
    [[nodiscard]] Result<void> count_cpu_cycles(std::int64_t cost) noexcept;
    [[nodiscard]] Result<Word> execute(const struct Instr& in) noexcept;
    [[nodiscard]] Result<Word> follow_fwd(Word v) const noexcept;
    [[nodiscard]] Result<void> quad_op(Word imm) noexcept;
    [[nodiscard]] Result<void> alu_op(Word imm) noexcept;
    [[nodiscard]] Result<void> dict_op(Word imm) noexcept;
    [[nodiscard]] Result<void> deque_op(Word imm) noexcept;
    [[nodiscard]] Word self_ptr() const noexcept;
    [[nodiscard]] Word z_queue_reverse(Word queue) noexcept;
    [[nodiscard]] Result<void> sponsor_op(Word imm) noexcept;
    [[nodiscard]] Result<void> actor_op(Word imm) noexcept;
    [[nodiscard]] Result<Word> end_op(Word imm) noexcept;
    [[nodiscard]] Word txn_effect() const noexcept;
    [[nodiscard]] Result<void> effect_send(Word sponsor, Word target, Word msg) noexcept;
    [[nodiscard]] Result<Word> effect_create(Word beh, Word state) noexcept;
    [[nodiscard]] Result<void> effect_become(Word beh, Word state) noexcept;
    Word actor_commit(Word me) noexcept;
    Word actor_abort() noexcept;
    Word audit_abort(Error error, Word reason) noexcept;
    [[nodiscard]] Result<void> process_event(Word sponsor, Word target, Word ep) noexcept;
    [[nodiscard]] Result<void> device_event(Word target, Word ep) noexcept;
    void end_continuation(Word kp, Word target) noexcept;
    void inbox_event(Word ep) noexcept;
    void waiting_event(Word ep) noexcept;
    // Words held for the host by devices (device interface).
    [[nodiscard]] std::vector<Word> gc_extra_roots() const;
    [[nodiscard]] Result<void> transfer_quota(Word (Machine::*get_q)(Word) const noexcept,
                                              void (Machine::*set_q)(Word, Word) noexcept,
                                              Error limit_error) noexcept;
    void record(Error e) const noexcept {
        if (fault_ == E_OK) fault_ = e;
    }
    void init_reserved_ram();
    void drop_proxy(Word proxy) noexcept;  // tells the proxy's device
    // The instruction at `ip`, from the cache for ROM when it is on.
    [[nodiscard]] Result<Instr> fetch(Word ip) noexcept;
    void drop_decoded(Raw base, Raw end) noexcept;
    void mark_rom(Raw ofs) noexcept;  // the range that holds `ofs`

    Config config_;
    std::vector<Quad> rom_;
    std::vector<DecodedInstr> decoded_;  // by ROM quad, as far as executed
    std::vector<Quad> ram_;
    mutable Error fault_ = E_OK;
    AuditFn audit_fn_;
    TraceFn trace_fn_;
    std::array<std::unique_ptr<Device>, DEVICE_MAX> devices_;
    Stop stop_ = Stop::idle;
    std::int64_t gc_count_ = 0;
    Raw gc_next_top_ = 0;
    Raw gc_next_available_ = 0;  // free quads and room to grow, near ram_max
    std::vector<RomRange> rom_ranges_;
    std::vector<std::uint8_t> rom_marks_;
    std::function<void()> after_gc_;
    std::int64_t steps_ = 0;
    std::int64_t instructions_ = 0;
    std::unique_ptr<NativeCompiler> native_;
    std::unique_ptr<NativeCache> cache_;
    // The native code is all that was made or loaded since the cache was asked.
    enum class CacheState : std::uint8_t { unasked, asked, dropped };
    CacheState cache_state_ = CacheState::unasked;
    std::int64_t native_instructions_ = 0;
    LeadQueue leads_;  // as long as the continuation queue, with a native_ only
    std::vector<std::uint8_t> path_costs_;
    std::int64_t ahead_ = 0;        // the sum of all leads
    std::int64_t ahead_quads_ = 0;  // the memory that they are yet to be charged
    std::unique_ptr<HostClock> clock_ = std::make_unique<RealClock>();
};

}  // namespace ufork
