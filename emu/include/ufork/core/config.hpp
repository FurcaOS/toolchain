// The configuration of a machine (emulator design §4, §7.1, §10.2).
#pragma once

#include <cstdint>

namespace ufork {

enum class Refill {
    always,  // top up the root sponsor's quotas whenever run_loop starts
    never,   // leave them; an exhausted quota returns its signal to the host
};

// Tests only: the default of Config::decoded_cache, so that a test run can
// turn the cache off for every machine it makes.
inline bool decoded_cache_default = true;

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
    // Tests only: move RAM on every allocation, so that the sanitizers catch
    // references into RAM held across an allocation.
    bool move_ram_on_alloc = false;
};

}  // namespace ufork
