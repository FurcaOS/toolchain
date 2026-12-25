// The interface between the machine and a compiler of native code (emulator
// design §7.6). The machine knows no processor: it decides what to compile
// and when to run it, and a NativeCompiler does both.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <span>
#include <string>
#include <type_traits>
#include <vector>

#include "ufork/core/config.hpp"
#include "ufork/core/instr.hpp"
#include "ufork/word.hpp"

namespace ufork {

// What native code reads when it is entered and writes when it returns, at
// offsets that generated code relies on.
struct NativeState {
    Quad* ram = nullptr;
    const Quad* rom = nullptr;
    std::uint64_t ram_top = 0;   // quads
    std::uint64_t rom_size = 0;  // quads
    const DecodedInstr* decoded = nullptr;
    std::int64_t budget = 0;  // the instructions it may still execute
    std::int64_t leave = 0;   // it returns at the first boundary where budget <= leave
    std::int64_t memory = 0;  // the memory quota left
    Word sp = NIL;
    Word free_first = NIL;     // the free list and its length, the fixnums and
    Word free_count = fix(0);  // pointers of the memory descriptor
    Word msg = UNDEF;          // the message and the actor's state
    Word state = UNDEF;
    // Makes the free list at least `quads` long, moving RAM if needed, and
    // updates this struct; false when RAM is full.
    bool (*refill)(NativeState*, std::uint64_t quads) noexcept = nullptr;
    void* machine = nullptr;
    // On return: the instruction to continue at, and 0 if native code got
    // there. Otherwise it retreated there: 1 if a quota or RAM may not suffice
    // for what comes, or the ROM quad of an instruction ahead with an operand
    // that native code does not handle.
    Word ip = UNDEF;
    std::uint64_t retreated = 0;
    // On return, unless it retreated: where NativeCompiler::compile put the
    // costs of the path that it executed last.
    std::uint64_t costs = 0;
};

// Offsets that a compiler can encode as they are, whatever the ABI.
static_assert(std::is_standard_layout_v<NativeState> && offsetof(NativeState, ram) == 0);
static_assert(offsetof(NativeState, sp) == 64 && offsetof(NativeState, retreated) == 128);
static_assert(offsetof(DecodedInstr, native) == 24 && sizeof(DecodedInstr) == 48);

struct NativeUnit {
    enum class Status : std::uint8_t {
        ok,
        unsupported,  // the instruction at the entry point cannot be compiled
        full,         // no room for more native code
    };
    Status status = Status::unsupported;
    const void* code = nullptr;
    std::uint16_t min_steps = 0;  // the instructions of the shortest path
};

class NativeCompiler {
public:
    virtual ~NativeCompiler() = default;
    NativeCompiler(const NativeCompiler&) = delete;
    NativeCompiler& operator=(const NativeCompiler&) = delete;
    NativeCompiler(NativeCompiler&&) = delete;
    NativeCompiler& operator=(NativeCompiler&&) = delete;

    // Compiles the unit that starts at quad `entry`, from quads of ROM in
    // [first, end), the range of one loaded file, without those that `decoded`
    // says are not to be compiled. Appends to `costs`, for each path, the
    // number of its instructions and the memory that each is charged.
    [[nodiscard]] virtual NativeUnit compile(std::span<const Quad> rom,
                                             std::span<const DecodedInstr> decoded, Raw entry,
                                             Raw first, Raw end,
                                             std::vector<std::uint8_t>& costs) = 0;
    virtual void run(NativeState& state, const void* code) noexcept = 0;
    // Forgets all native code.
    virtual void clear() noexcept = 0;

    // The used part of the memory for native code, from its start.
    [[nodiscard]] virtual std::span<const std::uint32_t> code() const noexcept = 0;
    // Takes over what code() of another compiler of the same build gave, while
    // this one has compiled nothing. Returns where it starts now, or null if
    // it does not fit or belongs to another build.
    [[nodiscard]] virtual const void* take_over(std::span<const std::uint32_t> code) noexcept = 0;

    // Since the compiler was made.
    [[nodiscard]] virtual std::int64_t units() const noexcept = 0;
    [[nodiscard]] virtual std::int64_t code_bytes() const noexcept = 0;

protected:
    NativeCompiler() = default;
};

struct RomRange;

// What a machine has learned about an instruction: the unit that starts there,
// and whether native code retreats because of it.
struct NativeEntry {
    std::uint32_t quad = 0;  // in ROM
    std::uint32_t code = 0;  // the unit, in instructions from the start of code(); 0 for none
    std::uint16_t min_steps = 0;
    std::uint16_t retreats = 0;
    std::uint8_t no_native = 0;
    std::array<std::uint8_t, 3> unused{};
};
static_assert(sizeof(NativeEntry) == 16 && std::is_trivially_copyable_v<NativeEntry>);

// All native code of a machine, for another one with the same ROM.
struct NativeSnapshot {
    std::span<const std::uint32_t> code;
    std::span<const NativeEntry> entries;  // by ascending quads
    std::span<const std::uint8_t> costs;
};

// Keeps native code between runs. A machine asks it once, before it compiles
// anything, and may hand its native code over at the end.
class NativeCache {
public:
    struct Report {
        std::int64_t units_loaded = 0;
        std::int64_t bytes_written = 0;
        std::string problem;  // why the cache was not used, or not written
    };

    virtual ~NativeCache() = default;
    NativeCache(const NativeCache&) = delete;
    NativeCache& operator=(const NativeCache&) = delete;
    NativeCache(NativeCache&&) = delete;
    NativeCache& operator=(NativeCache&&) = delete;

    // Calls `take` with the native code for exactly this ROM, if there is any;
    // `take` returns whether the machine could use it.
    virtual void load(std::span<const Quad> rom, std::span<const RomRange> ranges,
                      const std::function<bool(const NativeSnapshot&)>& take) = 0;
    // Offers the native code of a machine whose ROM did not change since load().
    virtual void save(std::span<const Quad> rom, std::span<const RomRange> ranges,
                      const NativeSnapshot& snapshot) = 0;
    [[nodiscard]] virtual const Report& report() const noexcept = 0;

protected:
    NativeCache() = default;
};

// Tests only: makes the compiler of every machine whose configuration does
// not switch the JIT compiler off.
// NOLINTNEXTLINE(cppcoreguidelines-avoid-non-const-global-variables)
inline std::unique_ptr<NativeCompiler> (*native_compiler_default)(const Config&) = nullptr;

}  // namespace ufork
