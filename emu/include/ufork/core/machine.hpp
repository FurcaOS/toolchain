// A uFork machine with 64-bit words (emulator design §3.4, §4, §7, §8).
//
// The algorithms port uFork's vm/rs/src/core.rs function by function: the
// reserved RAM, the queues and the sponsor quads keep its shapes, so that
// its tests carry over. Quads are read and written by value, never through
// references, because RAM is a growable vector.
#pragma once

#include <array>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <vector>

#include "ufork/core/config.hpp"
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

using Signal = Word;  // a sponsor's signal: #?, a fixnum error, or a control event

// Why run_loop returned.
enum class Stop { idle, limit, error };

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
    // Returns a range of ROM to the state of never-written quads.
    void rom_clear(Raw base, Raw count);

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
    [[nodiscard]] static constexpr Word ptr_to_cap(Word ptr) noexcept {
        return Word{ptr.raw | OPQ_RAW};
    }
    [[nodiscard]] static constexpr Word cap_to_ptr(Word cap) noexcept {
        return Word{cap.raw & ~OPQ_RAW};
    }

private:
    void set_field(Word p, Field f, Word v) noexcept;
    void record(Error e) const noexcept {
        if (fault_ == E_OK) fault_ = e;
    }
    void init_reserved_ram();
    void drop_proxy(Word proxy) noexcept;  // tells the proxy's device

    Config config_;
    std::vector<Quad> rom_;
    std::vector<Quad> ram_;
    mutable Error fault_ = E_OK;
};

}  // namespace ufork
