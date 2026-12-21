// libFuzzer target: builds a ROM of valid words (fixnums and ROM pointers
// into the ROM, as the loader admits) from the input, starts an actor at its
// first quad with a message of further words, and runs it under small
// quotas. Every instruction must end in a result or an error, never a crash.
#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>
#include <sstream>
#include <vector>

#include "ufork/core/instr.hpp"
#include "ufork/core/machine.hpp"
#include "ufork/devices/debug.hpp"

using namespace ufork;

namespace {

class Input {
public:
    explicit Input(std::span<const std::uint8_t> d) : d_{d} {}
    [[nodiscard]] bool empty() const noexcept { return i_ >= d_.size(); }
    std::uint8_t byte() noexcept { return empty() ? 0 : d_[i_++]; }

private:
    std::span<const std::uint8_t> d_;
    std::size_t i_ = 0;
};

// The op-codes of instr.hpp.
Num op_code(std::uint8_t b) {
    for (Num n = b % 0x1A;; n = (n + 1) % 0x1A) {
        if (is_op(n)) return n;
    }
}

// A word of a ROM of `quads` quads: mostly small fixnums, the reserved
// constants and pointers into the ROM.
Word word(Input& in, Raw quads) {
    const std::uint8_t kind = in.byte();
    const std::uint8_t v = in.byte();
    switch (kind % 5) {
        case 0:
        case 1:
            return fix(static_cast<std::int8_t>(v));  // -128 to 127, covers indices
        case 2:
            return Word::rom(v % ROM_BASE_OFS);  // #?, #nil, types, ...
        case 3:
            return Word::rom(ROM_BASE_OFS + v % quads);
        default:
            return fix(static_cast<Num>(v) << (kind % 7 * 8));  // large fixnums
    }
}

Quad quad(Input& in, Raw quads) {
    if (in.byte() % 4 != 0) {  // mostly instructions
        const Num op = op_code(in.byte());
        return Quad{INSTR_T, fix(op), word(in, quads), Word::rom(ROM_BASE_OFS + in.byte() % quads)};
    }
    return Quad{word(in, quads), word(in, quads), word(in, quads), word(in, quads)};
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    Input in{std::span{data, size}};
    Config c;
    c.ram_init = 256;
    c.ram_max = std::uint64_t{1} << 14;
    c.quota_memory = 2048;
    c.quota_events = 64;
    c.quota_cycles = 4096;
    c.refill = Refill::never;
    c.gc_free_divisor = 2;
    const std::uint8_t flags = in.byte();
    c.decoded_cache = (flags & 1) != 0;
    const Raw quads = 1 + in.byte() % 64;

    std::vector<Quad> rom;
    rom.reserve(quads);
    for (Raw q = 0; q < quads; ++q)
        rom.push_back(quad(in, quads));

    std::ostringstream out;
    Machine m{c};
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    if (m.rom_write(ROM_BASE_OFS, rom) != E_OK) return 0;

    // The message: a list of words, and with flag 2 the debug device.
    Word msg = NIL;
    for (int n = in.byte() % 4; n > 0; --n) {
        const auto p = m.reserve(Quad{PAIR_T, word(in, quads), msg, UNDEF});
        if (!p) return 0;
        msg = *p;
    }
    if ((flags & 2) != 0) {
        const auto p = m.reserve(Quad{PAIR_T, device_cap(0), msg, UNDEF});
        if (!p) return 0;
        msg = *p;
    }
    const auto actor = m.reserve(Quad{ACTOR_T, Word::rom(ROM_BASE_OFS), NIL, UNDEF});
    if (!actor) return 0;
    const auto ep = m.reserve(Quad{SPONSOR, Machine::ptr_to_cap(*actor), msg, NIL});
    if (!ep) return 0;
    m.event_enqueue(*ep);
    (void)m.run_loop(1 << 14);
    m.gc_collect();
    return 0;
}
