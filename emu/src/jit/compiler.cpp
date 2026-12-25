// The JIT compiler for AArch64 (emulator design §7.6).
//
// A unit is a tree of paths from one entry point: it follows both branches
// of an `if` and jumps to known places, up to a number of instructions. A
// path changes nothing that a program can see until its end, where it
// charges the quotas, writes the stack back and goes on to another unit.
// Whatever native code does not handle makes it retreat: it returns to the
// machine with the state as it was at the entry, and the interpreter
// executes the path, with its errors if there are any.
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <optional>
#include <span>
#include <utility>
#include <vector>

#include "stack_model.hpp"
#include "ufork/core/machine.hpp"
#include "ufork/fixnum.hpp"
#include "ufork/jit/a64.hpp"
#include "ufork/jit/code_memory.hpp"
#include "ufork/jit/jit.hpp"

namespace ufork::jit {

namespace {

using namespace a64;
using fixnum::MASK63;

// --- Registers ------------------------------------------------------------------

// x0 to x13 hold values. x14, x16, x17 and x30 are scratch: no value lives
// in them from one instruction to the next. x18 belongs to the host.
constexpr int POOL = 14;
constexpr Reg TMP0{16};
constexpr Reg TMP1{17};
constexpr Reg TMP2{14};
constexpr Reg TMP3{30};
constexpr Reg ROM_SIZE{15};
constexpr Reg STATE{19};
constexpr Reg RAM{20};
constexpr Reg ROM{21};
constexpr Reg BUDGET{22};
constexpr Reg MEMORY_LEFT{23};
constexpr Reg STACK{24};       // the uFork stack pointer, cell 0
constexpr Reg FREE_FIRST{25};  // the head of the free list
constexpr Reg RAM_TOP{26};
constexpr Reg LEAVE{27};
constexpr Reg FREE_COUNT{28};
constexpr Reg FP{29};
constexpr Reg LR{30};

Reg reg(int r) {
    return Reg{static_cast<std::uint32_t>(r)};
}

constexpr std::uint32_t FIELD_T = 0;
constexpr std::uint32_t FIELD_X = 8;
constexpr std::uint32_t FIELD_Y = 16;
constexpr std::uint32_t FIELD_Z = 24;
constexpr std::uint32_t QUAD_SHIFT = 5;
static_assert(sizeof(Quad) == 1U << QUAD_SHIFT);
// Native code finds an entry with two shifted additions.
static_assert(sizeof(DecodedInstr) == 48);

// offsetof takes the name of a field, which only a macro can pass on.
// NOLINTNEXTLINE(cppcoreguidelines-macro-usage)
#define UFORK_STATE(field) static_cast<std::uint32_t>(offsetof(NativeState, field))
static_assert(std::is_standard_layout_v<NativeState>);
static_assert(std::is_standard_layout_v<DecodedInstr>);

constexpr std::uint32_t FIX_BIT = 63;
constexpr std::uint32_t RAM_BIT = 62;
static_assert(MUT_RAW == Raw{1} << RAM_BIT);

// Values that live in registers at the end of an instruction; the rest of
// the pool is left for writing back.
constexpr int MAX_VALUES = 8;
constexpr int MAX_PATH = static_cast<int>(Machine::NATIVE_PATH_STEPS);
constexpr std::size_t MAX_WORDS = 16384;  // of machine code per unit; beyond it, a smaller unit
constexpr int MAX_UNIT = 64;              // instructions over all paths
constexpr int SLOTS = 80;                 // words on the host's stack for writing back

// Ends a path before an instruction that is not compiled, or for which there
// are not enough registers.
struct Cut {};

void load_constant(Assembler& a, Reg d, Raw v) {
    const auto half = [v](std::uint32_t i) {
        return static_cast<std::uint32_t>(v >> (16 * i)) & 0xFFFFU;
    };
    int zeros = 0;
    int ones = 0;
    for (std::uint32_t i = 0; i < 4; ++i) {
        zeros += half(i) == 0 ? 1 : 0;
        ones += half(i) == 0xFFFF ? 1 : 0;
    }
    if (bitmask(v)) {
        a.emit(orr(d, XZR, v));
        return;
    }
    const bool inverted = ones > zeros;
    const std::uint32_t skip = inverted ? 0xFFFF : 0;
    bool first = true;
    for (std::uint32_t i = 0; i < 4; ++i) {
        if (half(i) == skip) continue;
        if (!first) {
            a.emit(movk(d, half(i), 16 * i));
        } else {
            a.emit(inverted ? movn(d, half(i) ^ 0xFFFFU, 16 * i) : movz(d, half(i), 16 * i));
        }
        first = false;
    }
    if (first) a.emit(inverted ? movn(d, 0) : movz(d, 0));
}

// --- Code shared by all units -----------------------------------------------------

struct Shared {
    std::size_t enter = 0;   // in instructions from the start of the region
    std::size_t leave = 0;   // x0: the instruction pointer, x1: whether it retreated
    std::size_t refill = 0;  // x0: quads needed; x0 = 0 when RAM is full
};

constexpr std::array<std::pair<Reg, std::uint32_t>, 9> LOADED{{
    {RAM, UFORK_STATE(ram)},
    {ROM, UFORK_STATE(rom)},
    {RAM_TOP, UFORK_STATE(ram_top)},
    {ROM_SIZE, UFORK_STATE(rom_size)},
    {BUDGET, UFORK_STATE(budget)},
    {LEAVE, UFORK_STATE(leave)},
    {MEMORY_LEFT, UFORK_STATE(memory)},
    {FREE_FIRST, UFORK_STATE(free_first)},
    {FREE_COUNT, UFORK_STATE(free_count)},
}};

std::pair<std::vector<Code>, Shared> make_shared_code() {
    Assembler a;
    Shared s;
    constexpr std::uint32_t SLOT_BYTES = SLOTS * 8;
    static_assert(SLOT_BYTES % 16 == 0);
    // void enter(NativeState*, const void* code)
    s.enter = a.size();
    a.emit(sub(SP, SP, 96U));
    a.emit(stp(FP, LR, SP, 0));
    a.emit(add(FP, SP, 0U));
    for (std::uint32_t i = 0; i < 5; ++i)
        a.emit(stp(Reg{19 + 2 * i}, Reg{20 + 2 * i}, SP, static_cast<std::int32_t>(16 + 16 * i)));
    a.emit(sub(SP, SP, SLOT_BYTES));
    a.emit(mov(STATE, Reg{0}));
    for (const auto& [r, ofs] : LOADED)
        a.emit(ldr(r, STATE, ofs));
    a.emit(ldr(STACK, STATE, UFORK_STATE(sp)));
    a.emit(br(Reg{1}));
    s.leave = a.size();
    a.emit(str(Reg{0}, STATE, UFORK_STATE(ip)));
    a.emit(str(Reg{1}, STATE, UFORK_STATE(retreated)));
    a.emit(str(STACK, STATE, UFORK_STATE(sp)));
    a.emit(str(BUDGET, STATE, UFORK_STATE(budget)));
    a.emit(str(MEMORY_LEFT, STATE, UFORK_STATE(memory)));
    a.emit(str(FREE_FIRST, STATE, UFORK_STATE(free_first)));
    a.emit(str(FREE_COUNT, STATE, UFORK_STATE(free_count)));
    a.emit(add(SP, SP, SLOT_BYTES));
    for (std::uint32_t i = 0; i < 5; ++i)
        a.emit(ldp(Reg{19 + 2 * i}, Reg{20 + 2 * i}, SP, static_cast<std::int32_t>(16 + 16 * i)));
    a.emit(ldp(FP, LR, SP, 0));
    a.emit(add(SP, SP, 96U));
    a.emit(ret());
    // Called at the start of a unit, when no value is in a register.
    s.refill = a.size();
    a.emit(sub(SP, SP, 16U));
    a.emit(str(LR, SP, 0));
    a.emit(str(FREE_FIRST, STATE, UFORK_STATE(free_first)));
    a.emit(str(FREE_COUNT, STATE, UFORK_STATE(free_count)));
    a.emit(mov(Reg{1}, Reg{0}));
    a.emit(mov(Reg{0}, STATE));
    a.emit(ldr(TMP0, STATE, UFORK_STATE(refill)));
    a.emit(blr(TMP0));
    a.emit(and_(Reg{0}, Reg{0}, std::uint64_t{0xFF}));  // a bool leaves the other bits open
    a.emit(ldr(RAM, STATE, UFORK_STATE(ram)));
    a.emit(ldr(RAM_TOP, STATE, UFORK_STATE(ram_top)));
    a.emit(ldr(ROM_SIZE, STATE, UFORK_STATE(rom_size)));
    a.emit(ldr(FREE_FIRST, STATE, UFORK_STATE(free_first)));
    a.emit(ldr(FREE_COUNT, STATE, UFORK_STATE(free_count)));
    a.emit(ldr(LR, SP, 0));
    a.emit(add(SP, SP, 16U));
    a.emit(ret());
    return {a.finish(), s};
}

// --- One unit -----------------------------------------------------------------------

class UnitCompiler {
public:
    UnitCompiler(std::span<const Quad> rom, std::span<const DecodedInstr> decoded, Raw entry,
                 Raw first, Raw end, std::size_t position, const Shared& shared, int limit,
                 std::vector<std::uint8_t>& costs)
        : rom_{rom},
          decoded_{decoded},
          entry_{entry},
          first_{first},
          end_{end},
          leave_{a_.external(offset(shared.leave, position))},
          refill_{a_.external(offset(shared.refill, position))},
          retreat_{a_.make_label()},
          retreat_to_entry_{a_.make_label()},
          give_up_{retreat_},
          start_{a_.make_label()},
          limit_{limit},
          costs_{costs} {}

    // Nothing if the instruction at the entry point cannot be compiled.
    std::optional<std::vector<Code>> compile() {
        // Why it retreats: 1 when a quota or RAM does not suffice, or the quad
        // whose instruction found an operand that it does not handle.
        a_.bind(retreat_);
        a_.emit(movz(Reg{1}, 1));
        a_.bind(retreat_to_entry_);
        load_constant(a_, Reg{0}, entry_);
        a_.branch(b(0), leave_);
        a_.bind(start_);
        entry_offset_ = a_.size();
        // Enough free quads for every path; the number is filled in below.
        const Label refill = a_.make_label();
        a_.emit(lsl(TMP0, FREE_COUNT, 1));
        a_.emit(cmp(TMP0, 0U));
        a_.branch(b(Cond::lo, 0), refill);

        branches_.push_back({Path{}, entry_, std::nullopt});
        while (!branches_.empty()) {
            Branch next = std::move(branches_.back());
            branches_.pop_back();
            p_ = std::move(next.path);
            if (next.label) a_.bind(*next.label);
            follow(next.at);
            if (nothing_compiled_) return std::nullopt;
        }
        a_.at(entry_offset_ + 1) = cmp(TMP0, static_cast<std::uint32_t>(2 * allocations_));
        a_.bind(refill);
        load_constant(a_, Reg{0}, static_cast<Raw>(allocations_));
        a_.branch(bl(0), refill_);
        a_.branch(cbz(Reg{0}, 0), retreat_);
        a_.branch(b(0), start_);
        for (std::size_t i = 0; i < stubs_.size(); ++i)  // stubs may add stubs
            stubs_[i]();
        return a_.finish();
    }

    [[nodiscard]] std::size_t entry_offset() const noexcept { return entry_offset_; }
    [[nodiscard]] std::uint16_t min_steps() const noexcept {
        return static_cast<std::uint16_t>(min_steps_);
    }

private:
    // What is known at one point of a path.
    struct Path {
        StackModel stack;
        // Registers that hold the pointer to a cell, or the value in it. They
        // can always be read again, because cells change only at the end.
        std::array<int, POOL> pointer_to{};
        std::array<int, POOL> value_of{};
        int verified = 0;  // the cells known to exist
        int steps = 0;
        int memory = 0;                   // quads to charge
        std::vector<std::uint8_t> costs;  // the same, by instruction
        int allocations = 0;              // quads really taken
        std::vector<Raw> visited;
        Path() {
            pointer_to.fill(NONE);
            value_of.fill(NONE);
        }
    };
    struct Branch {
        Path path;
        Raw at;
        std::optional<Label> label;
    };
    static constexpr int NONE = -1;

    static std::int64_t offset(std::size_t to, std::size_t from) {
        return static_cast<std::int64_t>(to) - static_cast<std::int64_t>(from);
    }

    // --- Following the code ----------------------------------------------------------

    [[nodiscard]] bool compilable(Word ip) const {
        return ip.is_rom() && ip.ofs() >= first_ && ip.ofs() < end_ && is_instr(ip) &&
               !(ip.ofs() < decoded_.size() && decoded_[ip.ofs()].no_native);
    }
    [[nodiscard]] bool is_instr(Word ip) const {
        return ip.is_rom() && ip.ofs() < rom_.size() && rom_[ip.ofs()][T] == INSTR_T;
    }

    void follow(Raw q) {
        for (;;) {
            if (p_.steps > 0 &&
                (p_.steps >= MAX_PATH || total_ >= limit_ || !compilable(Word::rom(q)) ||
                 std::ranges::find(p_.visited, q) != p_.visited.end())) {
                finish_path(q, true);
                return;
            }
            const Path before = p_;
            const auto mark = a_.mark();
            const std::size_t stubs = stubs_.size();
            const std::size_t branches = branches_.size();
            try {
                p_.visited.push_back(q);
                step();
                pinned_ = 0;
                give_up_ = a_.make_label();
                gives_up_ = false;
                const std::optional<Raw> next = translate(q);
                if (gives_up_) report_retreat(q);
                if (!next) return;
                if (registers_in_use() > MAX_VALUES) throw Cut{};
                ++total_;
                if (a_.size() > MAX_WORDS) throw TooLarge{"unit"};
                q = *next;
            } catch (const Cut&) {
                a_.rewind(mark);
                stubs_.resize(stubs);
                branches_.erase(branches_.begin() + static_cast<std::ptrdiff_t>(branches),
                                branches_.end());
                p_ = before;
                if (p_.steps == 0) {
                    nothing_compiled_ = true;
                    return;
                }
                finish_path(q, false);
                return;
            }
        }
    }

    // Counts an instruction, and the quads that the interpreter would allocate
    // for the current one.
    void step() {
        ++p_.steps;
        p_.costs.push_back(0);
    }
    void charge(int quads) {
        p_.memory += quads;
        p_.costs.back() = static_cast<std::uint8_t>(p_.costs.back() + quads);
    }

    // The label to go to when the current instruction finds an operand that is
    // not handled here.
    Label give_up() {
        gives_up_ = true;
        return give_up_;
    }

    void report_retreat(Raw q) {
        stubs_.emplace_back([this, q, from = give_up_] {
            a_.bind(from);
            load_constant(a_, Reg{1}, q);
            a_.branch(b(0), retreat_to_entry_);
        });
    }

    // Translates the instruction at `q`; returns where the path goes on, or
    // nothing if it has ended.
    std::optional<Raw> translate(Raw q) {
        const auto in = decode(rom_[q]);
        if (!in) throw Cut{};
        // Where a continuation reaches something else than an instruction, it
        // ends; the interpreter does that.
        const auto next = [&]() -> Raw {
            if (!is_instr(in->next)) throw Cut{};
            return in->next.ofs();
        };
        const Word imm = in->imm;
        switch (in->op) {
            case Op::debug:
                break;
            case Op::push:
                push_constant(imm);
                break;
            case Op::drop:
                need(std::max(index(imm), 0));
                for (int n = index(imm); n > 0; --n)
                    (void)pop();
                break;
            case Op::dup: {
                const int n = std::max(index(imm), 0);
                need(n);
                const std::vector<Value> top(p_.stack.items.begin(), p_.stack.items.begin() + n);
                p_.stack.items.insert(p_.stack.items.begin(), top.begin(), top.end());
                charge(n);
                break;
            }
            case Op::roll:
                need(std::abs(index(imm)));
                p_.stack.roll(index(imm));
                break;
            case Op::pick:
                pick(index(imm));
                break;
            case Op::eq:
            case Op::typeq:
            case Op::cmp:
                return test(*in, next());
            case Op::if_: {
                need(1);
                return branch_on(pop(), *in);
            }
            case Op::assert_: {
                need(1);
                compare_with(use(pop()), imm.raw);
                a_.branch(b(Cond::ne, 0), give_up());
                break;
            }
            case Op::jump:
                return jump();
            case Op::alu:
                alu(imm);
                break;
            case Op::nth: {
                need(1);
                const int n = index(imm);
                push(item_of(pop(), n));
                break;
            }
            case Op::msg:
            case Op::state: {
                const int n = index(imm);
                const Reg r = fresh();
                a_.emit(ldr(r, STATE, in->op == Op::msg ? UFORK_STATE(msg) : UFORK_STATE(state)));
                push(item_of(in_reg(r), n));
                break;
            }
            case Op::pair:
                pair(index(imm));
                break;
            case Op::part:
                part(index(imm));
                break;
            case Op::quad:
                if (!imm.is_fix()) throw Cut{};
                if (imm.fix() > 0) {
                    make_quad(imm.fix());
                } else {
                    take_quad_apart(imm.fix());
                }
                break;
            default:
                throw Cut{};  // sponsor, actor, dict, deque, end
        }
        return next();
    }

    // An index operand; the interpreter reports the bad ones.
    static int index(Word imm) {
        if (!imm.is_fix() || imm.fix() < -32 || imm.fix() > 31) throw Cut{};
        return static_cast<int>(imm.fix());
    }

    // --- Registers ---------------------------------------------------------------------

    static Value in_reg(Reg r, bool fix = false) {
        return Value::in_reg(static_cast<int>(r.n), fix);
    }

    [[nodiscard]] bool holds_item(int r) const {
        return std::ranges::any_of(
            p_.stack.items, [r](const Value& v) { return v.kind == Value::Kind::reg && v.n == r; });
    }
    [[nodiscard]] int registers_in_use() const {
        int n = 0;
        for (int r = 0; r < POOL; ++r)
            n += holds_item(r) ? 1 : 0;
        return n;
    }
    void pin(Reg r) { pinned_ |= 1U << r.n; }
    [[nodiscard]] bool pinned(int r) const { return (pinned_ >> r & 1U) != 0; }

    // A register that holds nothing, if there is one.
    std::optional<Reg> idle() {
        const auto i = static_cast<std::size_t>(POOL);
        for (std::size_t r = 0; r < i; ++r) {
            const int n = static_cast<int>(r);
            if (pinned(n) || p_.pointer_to[r] != NONE || p_.value_of[r] != NONE || holds_item(n))
                continue;
            pin(reg(n));
            return reg(n);
        }
        return std::nullopt;
    }
    // A register to write to until the end of this instruction. If need be, it
    // forgets something that can be read again.
    Reg fresh() {
        if (const auto r = idle()) return *r;
        for (std::size_t r = 0; r < POOL; ++r) {
            const int n = static_cast<int>(r);
            if (pinned(n) || holds_item(n)) continue;
            p_.pointer_to[r] = NONE;
            p_.value_of[r] = NONE;
            pin(reg(n));
            return reg(n);
        }
        throw Cut{};
    }

    // --- Cells -------------------------------------------------------------------------

    // The host address of the quad at a RAM pointer: the shift removes the tag.
    void address(Reg d, Reg ptr) { a_.emit(add(d, RAM, ptr, QUAD_SHIFT)); }

    [[nodiscard]] std::optional<Reg> known_pointer(int cell) const {
        if (cell == 0) return STACK;
        for (int r = 0; r < POOL; ++r) {
            if (p_.pointer_to[static_cast<std::size_t>(r)] == cell) return reg(r);
        }
        return std::nullopt;
    }

    // The pointer to a cell, or for the first cell not verified the word where
    // it would be. The cells before it must be verified.
    Reg pointer(int cell) {
        if (const auto r = known_pointer(cell)) {
            pin(*r);
            return *r;
        }
        int from = 0;
        for (const int c : p_.pointer_to) {
            if (c < cell) from = std::max(from, c);
        }
        // `from` is 0 or a cell with a known pointer.
        Reg at = *known_pointer(from);  // NOLINT(bugprone-unchecked-optional-access)
        pin(at);
        std::optional<Reg> own;  // a register that this walk may overwrite
        for (int c = from + 1; c <= cell; ++c) {
            // Keep the pointers on the way as long as registers are idle.
            std::optional<Reg> spare = idle();
            if (!spare) spare = own;
            const Reg to = spare ? *spare : fresh();
            address(TMP0, at);
            a_.emit(ldr(to, TMP0, FIELD_Y));
            p_.pointer_to[to.n] = c;
            own = to;
            at = to;
        }
        return at;
    }

    // The address in `d` of the quad that `ptr` points to; goes to `no` unless
    // it is a quad of the type within RAM. Whatever native code follows in RAM
    // passes here or through dereference(), because programs can forge
    // sponsors, and thereby write numbers into quads that are not theirs.
    void checked_address(Reg d, Reg ptr, Word type, Label no) {
        a_.emit(eor(d, ptr, MUT_RAW));
        a_.emit(cmp(d, RAM_TOP));
        a_.branch(b(Cond::hs, 0), no);
        a_.emit(add(d, RAM, d, QUAD_SHIFT));
        a_.emit(ldr(TMP1, d, FIELD_T));
        a_.emit(cmp(TMP1, static_cast<std::uint32_t>(type.raw)));
        a_.branch(b(Cond::ne, 0), no);
    }

    // Makes sure that at least `n` cells exist: below the last is #nil.
    void verify(int n) {
        while (p_.verified < n) {
            const Reg r = pointer(p_.verified);
            checked_address(TMP0, r, PAIR_T, give_up());
            ++p_.verified;
            release_walk();
        }
    }
    // Pointers found on the way may give way to later ones.
    void release_walk() {
        for (std::uint32_t r = 0; r < POOL; ++r) {
            if (p_.pointer_to[r] != NONE) pinned_ &= ~(1U << r);
        }
    }

    // --- The stack ----------------------------------------------------------------------

    void need(int n) {
        verify(p_.stack.cells_for(n));
        p_.stack.take(n);
    }
    Value pop() { return p_.stack.pop(); }
    void push(Value v) {
        p_.stack.push(v);
        charge(1);
    }

    // The register with a value, which must not be changed.
    Reg use(const Value& v) {
        if (v.kind == Value::Kind::reg) {
            pin(reg(v.n));
            return reg(v.n);
        }
        if (v.kind == Value::Kind::constant) {
            const Reg r = fresh();
            load_constant(a_, r, v.raw);
            return r;
        }
        for (int r = 0; r < POOL; ++r) {
            if (p_.value_of[static_cast<std::size_t>(r)] == v.n) {
                pin(reg(r));
                return reg(r);
            }
        }
        const Reg ptr = pointer(v.n);
        const Reg r = fresh();
        address(TMP0, ptr);
        a_.emit(ldr(r, TMP0, FIELD_X));
        p_.value_of[r.n] = v.n;
        return r;
    }

    // --- Stack instructions ----------------------------------------------------------------

    void push_constant(Word v) {
        // Resolved forward references are followed by the interpreter.
        if (v.is_cap() || v.is_ram()) throw Cut{};
        if (v.is_rom() && (v.ofs() >= rom_.size() || rom_[v.ofs()][T] == FWD_REF_T)) throw Cut{};
        push(Value::constant(v));
    }

    void pick(int n) {
        if (n == 0) {
            push(Value::constant(UNDEF));
            return;
        }
        if (n < 0) {
            need(-n);
            const Value top = p_.stack.items.front();
            p_.stack.roll(n);
            push(top);
            return;
        }
        const auto have = static_cast<int>(p_.stack.items.size());
        if (n <= have) {
            push(p_.stack.items[static_cast<std::size_t>(n) - 1]);
            return;
        }
        // A copy of a deeper cell; the cells above it stay where they are.
        const int cell = p_.stack.taken + n - have - 1;
        verify(cell + 1);
        const Reg r = use(Value::in_cell(cell));
        p_.value_of[r.n] = NONE;  // now an item's
        push(in_reg(r));
    }

    // --- Pointers -------------------------------------------------------------------------

    // The host address of the quad that `v` points to; goes to `no` if it is
    // not a pointer, and retreats if it points outside memory.
    void dereference(Reg d, Reg v, Label no) {
        const Label unhandled = give_up();
        const Label not_ram = a_.make_label();
        const Label back = a_.make_label();
        a_.emit(eor(TMP0, v, MUT_RAW));
        a_.emit(cmp(TMP0, RAM_TOP));
        a_.branch(b(Cond::hs, 0), not_ram);
        a_.emit(add(d, RAM, TMP0, QUAD_SHIFT));
        a_.bind(back);
        stubs_.emplace_back([this, d, v, no, unhandled, not_ram, back] {
            a_.bind(not_ram);
            const Label neither = a_.make_label();
            a_.emit(cmp(v, ROM_SIZE));
            a_.branch(b(Cond::hs, 0), neither);
            a_.emit(add(d, ROM, v, QUAD_SHIFT));
            a_.branch(b(0), back);
            a_.bind(neither);
            if (no.id != unhandled.id) {
                // Pointers have no tag bit but that of RAM.
                a_.emit(and_(TMP0, v, ~MUT_RAW));
                a_.emit(lsr(TMP0, TMP0, 60));
                a_.branch(cbnz(TMP0, 0), no);
            }
            a_.branch(b(0), unhandled);
        });
    }

    // Goes to `no` unless `v` points to a quad of the type; its address in `d`.
    void dereference_type(Reg d, Reg v, Word type, Label no) {
        dereference(d, v, no);
        a_.emit(ldr(TMP1, d, FIELD_T));
        compare_with(TMP1, type.raw);
        a_.branch(b(Cond::ne, 0), no);
    }

    // core.rs extract_nth: item `n` of a list, its tail for n < 0, #? if the
    // list is too short.
    Value item_of(const Value& list, int n) {
        if (n == 0) return list;
        const Label no = a_.make_label();
        const Label done = a_.make_label();
        const Reg from = use(list);
        const Reg r = fresh();
        Reg at = from;
        for (int i = std::abs(n); i > 0; --i) {
            dereference_type(TMP2, at, PAIR_T, no);
            a_.emit(ldr(r, TMP2, n > 0 && i == 1 ? FIELD_X : FIELD_Y));
            at = r;
        }
        a_.bind(done);
        stubs_.emplace_back([this, r, no, done] {
            a_.bind(no);
            a_.emit(movz(r, static_cast<std::uint32_t>(UNDEF.raw)));
            a_.branch(b(0), done);
        });
        return in_reg(r);
    }

    // Takes a quad from the free list and fills it.
    Reg allocate(const std::array<Value, 4>& fields) {
        std::array<Reg, 4> from{XZR, XZR, XZR, XZR};
        for (const Value& v : fields) {  // before any of them is loaded
            if (v.kind == Value::Kind::reg) pin(reg(v.n));
        }
        for (std::size_t f = 0; f < 4; ++f) {
            if (fields[f].kind != Value::Kind::constant) from[f] = use(fields[f]);
        }
        const Reg r = fresh();
        checked_address(TMP0, FREE_FIRST, FREE_T, retreat_);
        a_.emit(ldr(TMP3, TMP0, FIELD_Z));
        for (std::size_t f = 0; f < 4; ++f) {
            Reg v = from[f];
            if (fields[f].kind == Value::Kind::constant && fields[f].raw != 0) {
                load_constant(a_, TMP1, fields[f].raw);
                v = TMP1;
            }
            a_.emit(str(v, TMP0, static_cast<std::uint32_t>(8 * f)));
        }
        a_.emit(mov(r, FREE_FIRST));
        a_.emit(mov(FREE_FIRST, TMP3));
        a_.emit(sub(FREE_COUNT, FREE_COUNT, 1U));
        ++p_.allocations;
        return r;
    }
    Reg allocate_pair(const Value& car, const Value& cdr) {
        return allocate({Value::constant(PAIR_T), car, cdr, Value::constant(UNDEF)});
    }

    // --- Pairs and quads --------------------------------------------------------------------

    void pair(int n) {
        if (n < 0) {
            push(Value::constant(UNDEF));
            return;
        }
        if (n == 0) return;
        need(n + 1);
        const std::vector<Value> v(p_.stack.items.begin(), p_.stack.items.begin() + n + 1);
        p_.stack.items.erase(p_.stack.items.begin(), p_.stack.items.begin() + n + 1);
        Value list = v[static_cast<std::size_t>(n)];
        for (int i = n; i-- > 0;) {
            // The items are not on the model any more: keep their registers,
            // but of the list only that of its first pair.
            pinned_ = 0;
            for (int k = 0; k <= i; ++k) {
                const Value& item = v[static_cast<std::size_t>(k)];
                if (item.kind == Value::Kind::reg) pin(reg(item.n));
            }
            list = in_reg(allocate_pair(v[static_cast<std::size_t>(i)], list));
        }
        if (n > 0) pin(reg(list.n));
        charge(n);
        push(list);
    }

    void part(int n) {
        need(1);
        const Value list = pop();
        if (n < 0) {
            push(Value::constant(UNDEF));
            return;
        }
        if (n == 0) return;
        // A list that is too short is left to the interpreter.
        Reg at = use(list);
        std::vector<Value> items;
        for (int i = 0; i < n; ++i) {
            dereference_type(TMP2, at, PAIR_T, give_up());
            const Reg item = fresh();
            const Reg rest = fresh();
            a_.emit(ldp(item, rest, TMP2, FIELD_X));
            items.push_back(in_reg(item));
            if (i > 0) pinned_ &= ~(1U << at.n);  // an earlier rest
            at = rest;
        }
        items.push_back(in_reg(at));
        p_.stack.items.insert(p_.stack.items.begin(), items.begin(), items.end());
        charge(n + 1);
    }

    void make_quad(Num n) {
        if (n > 4) throw Cut{};
        need(static_cast<int>(n));
        const Value t = pop();
        // Only a type known here and made by a program: the machine gives the
        // reserved types a meaning of their own.
        if (t.kind != Value::Kind::constant) throw Cut{};
        const Word type = Word::from_raw(t.raw);
        if (!type.is_rom() || type.ofs() >= rom_.size()) throw Cut{};
        if (type.ofs() < ROM_BASE_OFS && type != PAIR_T && type != DICT_T) throw Cut{};
        if (rom_[type.ofs()][T] != TYPE_T || rom_[type.ofs()][X] != fix(n - 1)) throw Cut{};
        std::array<Value, 4> fields{t, Value::constant(UNDEF), Value::constant(UNDEF),
                                    Value::constant(UNDEF)};
        for (std::size_t f = 1; f < static_cast<std::size_t>(n); ++f) {
            fields[f] = pop();
            if (fields[f].kind == Value::Kind::reg) pin(reg(fields[f].n));
        }
        const Reg r = allocate(fields);
        charge(1);
        push(in_reg(r));
    }

    void take_quad_apart(Num n) {
        if (n == 0 || n < -4) throw Cut{};
        need(1);
        const Reg v = use(pop());
        dereference(TMP2, v, give_up());
        // Others may change the machine's own quads, such as the quota of a
        // sponsor, and must be seen to do so at the right turn: only pairs,
        // dictionaries and quads of the program's own types are read here.
        const Label rare = a_.make_label();
        const Label constant = a_.make_label();
        const Label unhandled = give_up();
        a_.emit(ldr(TMP1, TMP2, FIELD_T));
        a_.emit(cmp(TMP1, static_cast<std::uint32_t>(PAIR_T.raw)));
        a_.branch(b(Cond::ne, 0), rare);
        a_.bind(constant);
        stubs_.emplace_back([this, v, rare, constant, unhandled] {
            a_.bind(rare);
            a_.branch(tbz(v, RAM_BIT, 0), constant);  // ROM never changes
            a_.emit(cmp(TMP1, static_cast<std::uint32_t>(DICT_T.raw)));
            a_.branch(b(Cond::eq, 0), constant);
            a_.emit(cmp(TMP1, static_cast<std::uint32_t>(ROM_BASE_OFS)));
            a_.branch(b(Cond::lo, 0), unhandled);
            a_.emit(cmp(TMP1, ROM_SIZE));
            a_.branch(b(Cond::hs, 0), unhandled);
            a_.emit(add(TMP0, ROM, TMP1, QUAD_SHIFT));
            a_.emit(ldr(TMP0, TMP0, FIELD_T));
            a_.emit(cmp(TMP0, static_cast<std::uint32_t>(TYPE_T.raw)));
            a_.branch(b(Cond::eq, 0), constant);
            a_.branch(b(0), unhandled);
        });
        for (auto f = static_cast<std::uint32_t>(-n); f-- > 0;) {
            const Reg r = fresh();
            a_.emit(ldr(r, TMP2, 8 * f));
            push(in_reg(r));
        }
    }

    // --- Arithmetic ------------------------------------------------------------------------

    void need_fix(const Value& v, Reg r) {
        if (v.kind == Value::Kind::constant && !v.is_fix) throw Cut{};
        if (!v.is_fix) a_.branch(tbz(r, FIX_BIT, 0), give_up());
    }

    void alu(Word imm) {
        if (!imm.is_fix()) throw Cut{};
        const auto op = static_cast<AluOp>(imm.fix());
        if (op == AluOp::not_) {
            need(1);
            const Value v = pop();
            const Reg a = use(v);
            need_fix(v, a);
            const Reg r = fresh();
            a_.emit(eor(r, a, MASK63));
            push(in_reg(r, true));
            return;
        }
        need(2);
        const Value w = pop();
        const Value v = pop();
        if (w.kind == Value::Kind::reg) pin(reg(w.n));
        const Reg n = use(v);
        need_fix(v, n);
        if (op == AluOp::lsl || op == AluOp::lsr || op == AluOp::asr || op == AluOp::rol ||
            op == AluOp::ror) {
            shift(op, n, w);
            return;
        }
        const Reg r = fresh();
        // A small constant needs no register.
        if (w.kind == Value::Kind::constant && w.is_fix && (op == AluOp::add || op == AluOp::sub)) {
            const Num c = Word::from_raw(w.raw).fix();
            if (c > -4096 && c < 4096) {
                const auto k = static_cast<std::uint32_t>(std::abs(c));
                a_.emit((op == AluOp::add) == (c >= 0) ? add(r, n, k) : sub(r, n, k));
                a_.emit(orr(r, r, DIR_RAW));
                push(in_reg(r, true));
                return;
            }
        }
        const Reg m = use(w);
        need_fix(w, m);
        switch (op) {
            case AluOp::and_:
                a_.emit(and_(r, n, m));
                break;
            case AluOp::or_:
                a_.emit(orr(r, n, m));
                break;
            // The tag bits of the operands cancel or carry out of the word;
            // the low 63 bits are those of the result.
            case AluOp::xor_:
                a_.emit(eor(r, n, m));
                a_.emit(orr(r, r, DIR_RAW));
                break;
            case AluOp::add:
                a_.emit(add(r, n, m));
                a_.emit(orr(r, r, DIR_RAW));
                break;
            case AluOp::sub:
                a_.emit(sub(r, n, m));
                a_.emit(orr(r, r, DIR_RAW));
                break;
            case AluOp::mul:
                a_.emit(mul(r, n, m));
                a_.emit(orr(r, r, DIR_RAW));
                break;
            case AluOp::div:
                divide(r, n, m);
                return;
            default:
                throw Cut{};
        }
        push(in_reg(r, true));
    }

    // Euclidean division: the remainder is never negative.
    void divide(Reg q, Reg n, Reg m) {
        const Reg r = fresh();
        const Reg d = fresh();
        const Label done = a_.make_label();
        a_.emit(sbfx(TMP0, n, 0, 63));
        a_.emit(sbfx(d, m, 0, 63));
        a_.branch(cbz(d, 0), give_up());
        a_.emit(sdiv(q, TMP0, d));
        a_.emit(msub(r, q, d, TMP0));
        a_.branch(tbz(r, 63, 0), done);
        a_.emit(asr(TMP1, d, 63));
        a_.emit(orr(TMP1, TMP1, std::uint64_t{1}));  // the sign of d, 1 or -1
        a_.emit(sub(q, q, TMP1));
        a_.emit(madd(r, TMP1, d, r));
        a_.bind(done);
        a_.emit(orr(q, q, DIR_RAW));
        a_.emit(orr(r, r, DIR_RAW));
        push(in_reg(r, true));
        push(in_reg(q, true));
    }

    // Shifts of the 63 bits of a fixnum. A count outside 0 to 62 is left to
    // the interpreter, and so are rotations by a count that is not constant.
    void shift(AluOp op, Reg n, const Value& count) {
        const Reg r = fresh();
        if (count.kind == Value::Kind::constant) {
            const Num c = Word::from_raw(count.raw).fix();
            if (!count.is_fix || c < 0 || c > 62) throw Cut{};
            auto k = static_cast<std::uint32_t>(c);
            switch (op) {
                case AluOp::lsl:
                    a_.emit(lsl(r, n, k));
                    break;
                case AluOp::lsr:
                    a_.emit(ubfx(r, n, k, 63 - k));
                    break;
                case AluOp::asr:
                    a_.emit(sbfx(r, n, k, 63 - k));
                    break;
                default:
                    if (op == AluOp::ror) k = (63 - k) % 63;
                    if (k == 0) {
                        a_.emit(mov(r, n));
                    } else {
                        a_.emit(ubfx(TMP0, n, 63 - k, k));
                        a_.emit(orr(r, TMP0, n, k));
                    }
                    break;
            }
        } else {
            const Reg c = use(count);
            a_.emit(eor(TMP1, c, DIR_RAW));
            a_.emit(cmp(TMP1, 62U));
            a_.branch(b(Cond::hi, 0), give_up());
            switch (op) {
                case AluOp::lsl:
                    a_.emit(lslv(r, n, TMP1));
                    break;
                case AluOp::lsr:
                    a_.emit(and_(r, n, MASK63));
                    a_.emit(lsrv(r, r, TMP1));
                    break;
                case AluOp::asr:
                    a_.emit(sbfx(r, n, 0, 63));
                    a_.emit(asrv(r, r, TMP1));
                    break;
                default:
                    throw Cut{};
            }
        }
        a_.emit(orr(r, r, DIR_RAW));
        push(in_reg(r, true));
    }

    // --- Conditions --------------------------------------------------------------------------

    void compare_with(Reg r, Raw constant) {
        if (constant < 4096) {
            a_.emit(cmp(r, static_cast<std::uint32_t>(constant)));
        } else {
            load_constant(a_, TMP0, constant);
            a_.emit(cmp(r, TMP0));
        }
    }

    // `eq`, `typeq` or `cmp`: goes on with the next instruction, or, if that is
    // an `if`, with both branches of it, without making the boolean.
    std::optional<Raw> test(const Instr& in, Raw next) {
        const Label no = a_.make_label();
        const Cond yes = condition(in, no);
        const auto then = decode(rom_[next]);
        if (then && then->op == Op::if_ && p_.steps < MAX_PATH && compilable(Word::rom(next)) &&
            is_instr(then->imm) && is_instr(then->next)) {
            // The boolean counts as pushed and popped.
            charge(1);
            step();
            ++total_;
            p_.visited.push_back(next);
            a_.branch(b(invert(yes), 0), no);
            branches_.push_back({p_, then->next.ofs(), no});
            return then->imm.ofs();
        }
        const Reg r = fresh();
        const Label done = a_.make_label();
        static_assert(TRUE.raw == FALSE.raw + 1);
        a_.emit(cset(r, yes));
        a_.emit(add(r, r, static_cast<std::uint32_t>(FALSE.raw)));
        a_.bind(done);
        stubs_.emplace_back([this, r, no, done] {
            a_.bind(no);
            a_.emit(movz(r, static_cast<std::uint32_t>(FALSE.raw)));
            a_.branch(b(0), done);
        });
        push(in_reg(r));
        return next;
    }

    // Emits a comparison; returns the condition under which the result is
    // true. It may also go to `no` when the result is false.
    Cond condition(const Instr& in, Label no) {
        if (in.op == Op::eq) {
            need(1);
            compare_with(use(pop()), in.imm.raw);
            return Cond::eq;
        }
        if (in.op == Op::typeq) {
            const Word type = in.imm;
            if (!type.is_rom() || type.ofs() >= rom_.size() || rom_[type.ofs()][T] != TYPE_T) {
                throw Cut{};
            }
            need(1);
            const Reg v = use(pop());
            if (type == FIXNUM_T) {
                a_.emit(tst(v, DIR_RAW));
                return Cond::ne;
            }
            if (type == ACTOR_T || type == PROXY_T) {
                a_.emit(lsr(TMP0, v, 60));
                a_.emit(cmp(TMP0, static_cast<std::uint32_t>((MUT_RAW | OPQ_RAW) >> 60)));
                return Cond::eq;
            }
            dereference(TMP2, v, no);
            a_.emit(ldr(TMP1, TMP2, FIELD_T));
            compare_with(TMP1, type.raw);
            return Cond::eq;
        }
        if (!in.imm.is_fix()) throw Cut{};
        need(2);
        const Value w = pop();
        const Value v = pop();
        if (w.kind == Value::Kind::reg) pin(reg(w.n));
        const Reg n = use(v);
        const auto op = static_cast<CmpOp>(in.imm.fix());
        if (op == CmpOp::eq || op == CmpOp::ne) {
            if (w.kind == Value::Kind::constant) {
                compare_with(n, w.raw);
            } else {
                a_.emit(cmp(n, use(w)));
            }
            return op == CmpOp::eq ? Cond::eq : Cond::ne;
        }
        const Reg m = use(w);
        need_fix(v, n);
        need_fix(w, m);
        // Without the tag bit, the sign of a fixnum is that of the word.
        a_.emit(lsl(TMP0, n, 1));
        a_.emit(cmp(TMP0, m, 1));
        switch (op) {
            case CmpOp::ge:
                return Cond::ge;
            case CmpOp::gt:
                return Cond::gt;
            case CmpOp::lt:
                return Cond::lt;
            case CmpOp::le:
                return Cond::le;
            default:
                throw Cut{};
        }
    }

    std::optional<Raw> branch_on(const Value& v, const Instr& in) {
        if (!is_instr(in.imm) || !is_instr(in.next)) throw Cut{};
        if (v.kind == Value::Kind::constant) {
            const bool falsy = (v.raw << 1) == 0 || v.raw <= FALSE.raw;
            return (falsy ? in.next : in.imm).ofs();
        }
        static_assert(UNDEF.raw == 0 && NIL.raw == 1 && FALSE.raw == 2);
        const Reg r = use(v);
        const Label no = a_.make_label();
        a_.emit(lsl(TMP0, r, 1));
        a_.branch(cbz(TMP0, 0), no);  // the fixnum 0
        a_.emit(cmp(r, static_cast<std::uint32_t>(FALSE.raw)));
        a_.branch(b(Cond::ls, 0), no);
        branches_.push_back({p_, in.next.ofs(), no});
        return in.imm.ofs();
    }

    std::optional<Raw> jump() {
        need(1);
        const Value k = pop();
        if (k.kind == Value::Kind::constant) {
            if (!is_instr(Word::from_raw(k.raw))) throw Cut{};
            return k.raw;
        }
        const Reg r = use(k);
        a_.emit(cmp(r, ROM_SIZE));
        a_.branch(b(Cond::hs, 0), give_up());
        a_.emit(add(TMP0, ROM, r, QUAD_SHIFT));
        a_.emit(ldr(TMP0, TMP0, FIELD_T));
        a_.emit(cmp(TMP0, static_cast<std::uint32_t>(INSTR_T.raw)));
        a_.branch(b(Cond::ne, 0), give_up());
        if (registers_in_use() > MAX_VALUES) throw Cut{};
        write_back(r);
        const Label out = a_.make_label();
        leave_if_due(out);
        a_.emit(ldr(TMP0, STATE, UFORK_STATE(decoded)));
        a_.emit(add(TMP1, r, r, 1));        // 3 * q
        a_.emit(add(TMP0, TMP0, TMP1, 4));  // + 48 * q
        a_.emit(ldr(TMP0, TMP0, static_cast<std::uint32_t>(offsetof(DecodedInstr, native))));
        a_.branch(cbz(TMP0, 0), out);
        a_.emit(br(TMP0));
        stubs_.emplace_back([this, r, out, costs = record_costs()] {
            a_.bind(out);
            leave_costs(costs);
            a_.emit(mov(Reg{0}, r));
            a_.emit(movz(Reg{1}, 0));
            a_.branch(b(0), leave_);
        });
        return std::nullopt;
    }

    // --- The end of a path -------------------------------------------------------------------

    // Keeps what each instruction of the path is charged; returns where.
    std::size_t record_costs() {
        const std::size_t at = costs_.size();
        costs_.push_back(static_cast<std::uint8_t>(p_.costs.size()));
        costs_.insert(costs_.end(), p_.costs.begin(), p_.costs.end());
        return at;
    }
    void leave_costs(std::size_t at) {
        load_constant(a_, TMP0, at);
        a_.emit(str(TMP0, STATE, UFORK_STATE(costs)));
    }

    void leave_if_due(Label out) {
        a_.emit(cmp(BUDGET, LEAVE));
        a_.branch(b(Cond::le, 0), out);
    }

    // Goes on at quad `q`, in native code if there is any, unless the
    // interpreter has to execute the instruction there.
    void finish_path(Raw q, bool native) {
        pinned_ = 0;
        write_back(std::nullopt);
        const Label out = a_.make_label();
        if (native) {
            leave_if_due(out);
            if (q == entry_) {
                a_.branch(b(0), start_);
            } else {
                a_.emit(ldr(TMP0, STATE, UFORK_STATE(decoded)));
                load_constant(a_, TMP1, q * sizeof(DecodedInstr) + offsetof(DecodedInstr, native));
                a_.emit(ldr(TMP0, TMP0, TMP1));
                a_.branch(cbz(TMP0, 0), out);
                a_.emit(br(TMP0));
            }
        }
        a_.bind(out);
        leave_costs(record_costs());
        load_constant(a_, Reg{0}, q);
        a_.emit(movz(Reg{1}, 0));
        a_.branch(b(0), leave_);
    }

    // Where a word is kept while the stack is written back.
    struct Place {
        Reg r = XZR;
        int slot = NONE;
    };

    // Checks the next quads of the free list, while the path can still retreat,
    // and makes them pairs. A quad that is in the list twice fails the check
    // the second time.
    void claim_quads(int n) {
        if (n == 0) return;
        a_.emit(movz(TMP3, static_cast<std::uint32_t>(PAIR_T.raw)));
        Reg at = FREE_FIRST;
        for (int i = 0; i < n; ++i) {
            checked_address(TMP0, at, FREE_T, retreat_);
            a_.emit(str(TMP3, TMP0, FIELD_T));
            if (i + 1 < n) a_.emit(ldr(TMP2, TMP0, FIELD_Z));
            at = TMP2;
        }
    }

    // Charges the path and makes the stack in RAM that of the model. `keep`
    // is a register that must survive.
    void write_back(std::optional<Reg> keep) {
        a_.emit(cmp(BUDGET, static_cast<std::uint32_t>(p_.steps)));
        a_.branch(b(Cond::lo, 0), retreat_);
        if (p_.memory > 0) {
            if (p_.memory >= 4096) throw EncodingError{"memory of a path"};
            a_.emit(cmp(MEMORY_LEFT, static_cast<std::uint32_t>(p_.memory)));
            a_.branch(b(Cond::lo, 0), retreat_);
        }

        const std::vector<Value>& items = p_.stack.items;
        const int taken = p_.stack.taken;
        const WriteBack plan = plan_write_back(p_.stack);
        const int count = static_cast<int>(items.size());
        claim_quads(plan.allocations);
        const auto cell_below = [&](int i) {
            return i + 1 < count ? plan.items[static_cast<std::size_t>(i) + 1].cell : taken;
        };

        // First read everything that is needed from the cells: the pointers,
        // and the values that are copied.
        std::vector<bool> needed(static_cast<std::size_t>(taken) + 1, false);
        needed[0] = false;  // in STACK
        for (int i = 0; i < count; ++i) {
            const WriteBack::Item& item = plan.items[static_cast<std::size_t>(i)];
            if (item.cell > 0 && (item.store_value || item.store_link || i == 0)) {
                needed[static_cast<std::size_t>(item.cell)] = true;
            }
            if (item.store_link && cell_below(i) > 0) {
                needed[static_cast<std::size_t>(cell_below(i))] = true;
            }
        }
        if (count == 0 && taken > 0) needed[static_cast<std::size_t>(taken)] = true;

        std::uint32_t busy = keep ? 1U << keep->n : 0;
        for (const Value& v : items) {
            if (v.kind == Value::Kind::reg) busy |= 1U << static_cast<std::uint32_t>(v.n);
        }
        std::vector<Place> pointers(needed.size());
        std::vector<Place> values(items.size());
        pointers[0].r = STACK;
        // Registers that already hold what is needed keep it.
        for (std::size_t r = 0; r < POOL; ++r) {
            const int c = p_.pointer_to[r];
            if (c != NONE && (busy >> r & 1U) == 0 && c <= taken) {
                if (needed[static_cast<std::size_t>(c)]) busy |= 1U << r;
            }
        }
        int slots = 0;
        const auto new_place = [&]() -> Place {
            for (std::uint32_t r = 0; r < POOL; ++r) {
                if ((busy >> r & 1U) != 0) continue;
                busy |= 1U << r;
                return Place{Reg{r}, NONE};
            }
            if (slots >= SLOTS) throw TooLarge{"slots for writing back"};
            return Place{XZR, slots++};
        };
        const auto save = [&](const Place& to, Reg from) {
            if (to.slot == NONE) {
                if (to.r != from) a_.emit(mov(to.r, from));
            } else {
                a_.emit(str(from, SP, static_cast<std::uint32_t>(8 * to.slot)));
            }
        };
        // The cells whose values are copied into other cells.
        std::vector<std::vector<std::size_t>> copies(static_cast<std::size_t>(taken));
        for (std::size_t i = 0; i < items.size(); ++i) {
            if (!plan.items[i].store_value) continue;
            if (items[i].kind == Value::Kind::cell) {
                copies[static_cast<std::size_t>(items[i].n)].push_back(i);
            }
        }
        // One walk down the cells, in TMP2, from the last register known.
        int last = 0;
        for (int c = 1; c <= taken; ++c) {
            const auto i = static_cast<std::size_t>(c);
            if (needed[i] || (c < taken && !copies[i].empty())) last = c;
        }
        int at = 0;  // the cell that TMP2 points to; 0 is STACK
        Reg walk = STACK;
        const auto copy_values = [&](int c, Reg ptr) {
            if (c >= taken || copies[static_cast<std::size_t>(c)].empty()) return;
            const Place to = new_place();
            address(TMP0, ptr);
            a_.emit(ldr(TMP1, TMP0, FIELD_X));
            save(to, TMP1);
            for (const std::size_t i : copies[static_cast<std::size_t>(c)])
                values[i] = to;
        };
        copy_values(0, STACK);
        for (int c = 1; c <= last; ++c) {
            const auto i = static_cast<std::size_t>(c);
            if (!needed[i] && (c == taken || copies[i].empty())) continue;
            // Start from the nearest pointer that a register still holds.
            for (std::uint32_t r = 0; r < POOL; ++r) {
                const int known = p_.pointer_to[r];
                const bool intact = known != NONE && known <= taken && known > at && known <= c &&
                                    needed[static_cast<std::size_t>(known)];
                if (intact) {
                    at = known;
                    walk = Reg{r};
                }
            }
            for (; at < c; ++at) {
                address(TMP0, walk);
                a_.emit(ldr(TMP2, TMP0, FIELD_Y));
                walk = TMP2;
            }
            if (needed[i]) {
                bool held = false;
                for (std::uint32_t r = 0; r < POOL; ++r) {
                    if (p_.pointer_to[r] == c) {
                        pointers[i].r = Reg{r};
                        held = true;
                        break;
                    }
                }
                if (!held) {
                    pointers[i] = new_place();
                    save(pointers[i], walk);
                }
            }
            copy_values(c, walk);
        }

        // Then write from the bottom up. TMP1 holds the word of the item below
        // when that is a new quad.
        const auto fetch = [&](const Place& from, Reg into) {
            if (from.slot == NONE) return from.r;
            a_.emit(ldr(into, SP, static_cast<std::uint32_t>(8 * from.slot)));
            return into;
        };
        const auto value = [&](int i, Reg into) {
            const Value& v = items[static_cast<std::size_t>(i)];
            if (v.kind == Value::Kind::reg) return reg(v.n);
            if (v.kind == Value::Kind::cell)
                return fetch(values[static_cast<std::size_t>(i)], into);
            if (v.raw == 0) return XZR;
            load_constant(a_, into, v.raw);
            return into;
        };
        const auto below = [&](int i, Reg into) {
            const int c = cell_below(i);
            return c == WriteBack::NEW ? TMP1 : fetch(pointers[static_cast<std::size_t>(c)], into);
        };
        for (int i = count; i-- > 0;) {
            const WriteBack::Item& item = plan.items[static_cast<std::size_t>(i)];
            if (item.cell == WriteBack::NEW) {
                const Reg link = below(i, TMP1);
                address(TMP0, FREE_FIRST);
                a_.emit(ldr(TMP3, TMP0, FIELD_Z));
                a_.emit(stp(link, XZR, TMP0, FIELD_Y));
                a_.emit(str(value(i, TMP2), TMP0, FIELD_X));
                a_.emit(mov(TMP1, FREE_FIRST));
                a_.emit(mov(FREE_FIRST, TMP3));
                a_.emit(sub(FREE_COUNT, FREE_COUNT, 1U));
                continue;
            }
            if (!item.store_value && !item.store_link) continue;
            address(TMP0, fetch(pointers[static_cast<std::size_t>(item.cell)], TMP2));
            if (item.store_link) a_.emit(str(below(i, TMP2), TMP0, FIELD_Y));
            if (item.store_value) a_.emit(str(value(i, TMP2), TMP0, FIELD_X));
        }
        const int top = count > 0 ? plan.items.front().cell : taken;
        if (top == WriteBack::NEW) {
            a_.emit(mov(STACK, TMP1));
        } else if (top != 0) {
            const Reg r = fetch(pointers[static_cast<std::size_t>(top)], STACK);
            if (r != STACK) a_.emit(mov(STACK, r));
        }

        a_.emit(sub(BUDGET, BUDGET, static_cast<std::uint32_t>(p_.steps)));
        if (p_.memory > 0) {
            a_.emit(sub(MEMORY_LEFT, MEMORY_LEFT, static_cast<std::uint32_t>(p_.memory)));
        }
        allocations_ = std::max(allocations_, p_.allocations + plan.allocations);
        min_steps_ = std::min(min_steps_, p_.steps);
    }

    std::span<const Quad> rom_;
    std::span<const DecodedInstr> decoded_;
    Raw entry_;
    Raw first_;
    Raw end_;
    Assembler a_;
    Label leave_;
    Label refill_;
    Label retreat_;
    Label retreat_to_entry_;
    Label give_up_;  // of the current instruction
    bool gives_up_ = false;
    Label start_;
    std::size_t entry_offset_ = 0;
    Path p_;
    std::uint32_t pinned_ = 0;  // registers in use by the current instruction
    std::vector<Branch> branches_;
    std::vector<std::function<void()>> stubs_;  // rare cases, after the paths
    int limit_;                                 // of instructions over all paths
    int total_ = 0;
    int allocations_ = 0;  // the most quads that a path takes
    int min_steps_ = MAX_PATH;
    bool nothing_compiled_ = false;
    std::vector<std::uint8_t>& costs_;
};

// --- The compiler ----------------------------------------------------------------------

class Compiler final : public NativeCompiler {
public:
    Compiler(CodeMemory memory, const Shared& shared, std::size_t shared_size, bool checked)
        : memory_{std::move(memory)},
          shared_{shared},
          shared_size_{shared_size},
          used_{shared_size},
          checked_{checked} {}

    [[nodiscard]] NativeUnit compile(std::span<const Quad> rom,
                                     std::span<const DecodedInstr> decoded, Raw entry, Raw first,
                                     Raw end, std::vector<std::uint8_t>& costs) override {
        if (broken_) return {};
        const std::size_t before = costs.size();
        const NativeUnit unit = compile(rom, decoded, entry, first, end, costs, MAX_UNIT);
        if (unit.code == nullptr) costs.resize(before);
        return unit;
    }

    // A unit of at most about `limit` instructions, or of fewer if its code gets
    // too large, which takes many copies of a deep stack.
    [[nodiscard]] NativeUnit compile(std::span<const Quad> rom,
                                     std::span<const DecodedInstr> decoded, Raw entry, Raw first,
                                     Raw end, std::vector<std::uint8_t>& costs, int limit) {
        const std::size_t before = costs.size();
        UnitCompiler unit{rom, decoded, entry, first, end, used_, shared_, limit, costs};
        std::optional<std::vector<Code>> code;
        try {
            code = unit.compile();
        } catch (const TooLarge&) {
            costs.resize(before);
            if (limit > 1) return compile(rom, decoded, entry, first, end, costs, limit / 4);
            return {};
        } catch (const EncodingError& e) {
            // A mistake of this compiler, which tests must not miss.
            if (checked_) {
                std::fprintf(stderr, "jit: cannot encode: %s\n", e.what());
                std::abort();
            }
            return {};
        }
        if (!code) return {};
        if (code->size() * sizeof(Code) > memory_.size() - used_ * sizeof(Code)) {
            // A unit that does not even fit alone is not tried again.
            const auto status =
                used_ == shared_size_ ? NativeUnit::Status::unsupported : NativeUnit::Status::full;
            return {.status = status, .code = nullptr, .min_steps = 0};
        }
        if (!memory_.write(used_ * sizeof(Code), *code)) {
            // The page may not be executable any more: use no native code.
            broken_ = true;
            return {.status = NativeUnit::Status::full, .code = nullptr, .min_steps = 0};
        }
        const std::byte* at = memory_.base() + (used_ + unit.entry_offset()) * sizeof(Code);
        used_ += code->size();
        ++units_;
        bytes_ += static_cast<std::int64_t>(code->size() * sizeof(Code));
        return {.status = NativeUnit::Status::ok, .code = at, .min_steps = unit.min_steps()};
    }

    UFORK_CALLS_GENERATED_CODE void run(NativeState& state, const void* code) noexcept override {
        using Enter = void (*)(NativeState*, const void*);
        const auto enter = std::bit_cast<Enter>(memory_.base() + shared_.enter * sizeof(Code));
        enter(&state, code);
    }

    void clear() noexcept override { used_ = shared_size_; }

    [[nodiscard]] std::span<const std::uint32_t> code() const noexcept override {
        // NOLINTNEXTLINE(*-reinterpret-cast)
        return {reinterpret_cast<const std::uint32_t*>(memory_.base()), used_};
    }
    [[nodiscard]] const void* take_over(std::span<const std::uint32_t> code) noexcept override {
        const auto own = this->code();
        if (broken_ || used_ != shared_size_ || code.size() < used_) return nullptr;
        if (code.size_bytes() > memory_.size()) return nullptr;
        // Units branch to the shared code.
        if (!std::ranges::equal(own, code.first(used_))) return nullptr;
        if (!memory_.write(shared_size_ * sizeof(Code), code.subspan(shared_size_))) {
            broken_ = true;
            return nullptr;
        }
        used_ = code.size();
        return memory_.base();
    }
    [[nodiscard]] std::int64_t units() const noexcept override { return units_; }
    [[nodiscard]] std::int64_t code_bytes() const noexcept override { return bytes_; }

private:
    CodeMemory memory_;
    Shared shared_;
    std::size_t shared_size_;
    std::size_t used_;  // in instructions
    bool checked_;
    bool broken_ = false;
    std::int64_t units_ = 0;
    std::int64_t bytes_ = 0;
};

}  // namespace

std::expected<std::unique_ptr<NativeCompiler>, std::string> make_compiler(const Config& config) {
    auto memory = CodeMemory::create(config.jit_code_limit);
    if (!memory) return std::unexpected("no executable memory: " + memory.error());
    const auto [code, shared] = make_shared_code();
    if (!memory->write(0, code)) {
        return std::unexpected(std::string{"no executable memory: it cannot be written"});
    }
    return std::make_unique<Compiler>(std::move(*memory), shared, code.size(), config.jit_checked);
}

}  // namespace ufork::jit
