// The configuration of a machine (emulator design §4, §7.1, §10.2).
#pragma once

#include <cstdint>

namespace ufork {

enum class Refill {
    always,  // top up the root sponsor's quotas whenever run_loop starts
    never,   // leave them; an exhausted quota returns its signal to the host
};

// Whether to run hot code as native code (emulator design §7.6).
enum class Jit : std::uint8_t {
    off,        // the interpreter alone
    automatic,  // native code where the host supports it
    on,         // native code; the host must support it
};

// NOLINTBEGIN(cppcoreguidelines-avoid-non-const-global-variables): tests set them
// Tests only: the default of Config::decoded_cache, so that a test run can
// turn the cache off for every machine it makes.
inline bool decoded_cache_default = true;
// Likewise for the JIT compiler; see also native_compiler_default.
inline Jit jit_default = Jit::off;
inline std::uint32_t jit_threshold_default = 16;
inline std::uint32_t jit_lead_default = 64;
inline std::size_t jit_code_limit_default = std::size_t{32} << 20;
inline bool jit_checked_default = false;
// NOLINTEND(cppcoreguidelines-avoid-non-const-global-variables)

struct Config {
    std::uint64_t rom_max = std::uint64_t{1} << 20;   // quads
    std::uint64_t ram_init = std::uint64_t{1} << 16;  // quads
    std::uint64_t ram_max = std::uint64_t{1} << 22;   // quads
    std::int64_t quota_memory = std::int64_t{1} << 20;
    std::int64_t quota_events = std::int64_t{1} << 16;
    std::int64_t quota_cycles = std::int64_t{1} << 24;
    Refill refill = Refill::always;
    // Collect garbage between instructions, after a transaction or during a
    // long one, when fewer than ram_size / divisor quads are free.
    std::uint64_t gc_free_divisor = 8;
    // Deterministic mode (§10.2): a virtual clock of 1 µs per instruction
    // that jumps to the next deadline when idle; devices use `seed` and read
    // their input before the run.
    bool deterministic = false;
    std::uint64_t seed = 0;
    // Keep decoded instructions per ROM quad (§7.5).
    bool decoded_cache = decoded_cache_default;
    // The JIT compiler, which needs the decoded-instruction cache: whether to
    // use it, how often an entry point runs before it is compiled, and the
    // most bytes of native code to keep.
    Jit jit = jit_default;
    std::uint32_t jit_threshold = jit_threshold_default;
    std::size_t jit_code_limit = jit_code_limit_default;
    // The most instructions that a handler runs ahead of its turns while
    // others are runnable; with 0, native code then does not run.
    std::uint32_t jit_lead = jit_lead_default;
    // Tests only: abort on an instruction that cannot be encoded.
    bool jit_checked = jit_checked_default;
    // Tests only: move RAM on every allocation, so that the sanitizers catch
    // references into RAM held across an allocation.
    bool move_ram_on_alloc = false;
};

}  // namespace ufork
