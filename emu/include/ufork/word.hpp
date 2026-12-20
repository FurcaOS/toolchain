// Words and quads of a uFork machine with 64-bit words (emulator design §4.1).
#pragma once

#include <array>
#include <bit>
#include <cstddef>
#include <cstdint>

namespace ufork {

using Raw = std::uint64_t;  // the bits of a word
using Num = std::int64_t;   // the value of a fixnum

inline constexpr Raw MSK_RAW = 0xF000'0000'0000'0000;  // type-tag bits
inline constexpr Raw DIR_RAW = 0x8000'0000'0000'0000;  // 1 = direct (fixnum)
inline constexpr Raw MUT_RAW = 0x4000'0000'0000'0000;  // 1 = read-write (RAM)
inline constexpr Raw OPQ_RAW = 0x2000'0000'0000'0000;  // 1 = opaque (capability)
inline constexpr Raw OFS_MASK = ~MSK_RAW;              // the 60-bit offset of a pointer

inline constexpr Num FIX_MIN = -(Num{1} << 62);
inline constexpr Num FIX_MAX = (Num{1} << 62) - 1;
inline constexpr Raw OFS_LIMIT = Raw{1} << 60;  // offsets of pointers are below this

// A word. Any bit pattern is a value; the type is in the top four bits:
// 1xxx fixnum, 0000 ROM pointer, 0100 RAM pointer, 0110 capability. The
// patterns 0001, 0010, 0011, 0101 and 0111 are never made.
struct Word {
    Raw raw;

    [[nodiscard]] static constexpr Word from_raw(Raw r) noexcept { return Word{r}; }

    // The fixnum n, wrapped into the 63-bit range.
    [[nodiscard]] static constexpr Word from_fix(Num n) noexcept {
        return Word{DIR_RAW | (static_cast<Raw>(n) & ~DIR_RAW)};
    }
    [[nodiscard]] static constexpr Word rom(Raw q) noexcept { return Word{q & OFS_MASK}; }
    [[nodiscard]] static constexpr Word ram(Raw r) noexcept {
        return Word{MUT_RAW | (r & OFS_MASK)};
    }
    [[nodiscard]] static constexpr Word cap(Raw r) noexcept {
        return Word{OPQ_RAW | MUT_RAW | (r & OFS_MASK)};
    }

    [[nodiscard]] constexpr Raw tag() const noexcept { return raw & MSK_RAW; }
    [[nodiscard]] constexpr bool is_fix() const noexcept { return (raw & DIR_RAW) != 0; }
    [[nodiscard]] constexpr bool is_rom() const noexcept { return tag() == 0; }
    [[nodiscard]] constexpr bool is_ram() const noexcept { return tag() == MUT_RAW; }
    [[nodiscard]] constexpr bool is_cap() const noexcept { return tag() == (MUT_RAW | OPQ_RAW); }
    // A pointer that can be followed: ROM or RAM, not a capability.
    [[nodiscard]] constexpr bool is_ptr() const noexcept { return is_rom() || is_ram(); }

    // The value of a fixnum: bits 0 to 62, sign-extended from bit 62.
    [[nodiscard]] constexpr Num fix() const noexcept { return std::bit_cast<Num>(raw << 1) >> 1; }
    // The offset of a pointer or capability.
    [[nodiscard]] constexpr Raw ofs() const noexcept { return raw & OFS_MASK; }

    friend constexpr bool operator==(Word, Word) noexcept = default;
};

static_assert(sizeof(Word) == 8);

// A quad: the fields T, X, Y and Z.
using Quad = std::array<Word, 4>;
enum Field : std::size_t { T = 0, X = 1, Y = 2, Z = 3 };

static_assert(sizeof(Quad) == 32);

[[nodiscard]] constexpr Word fix(Num n) noexcept {
    return Word::from_fix(n);
}

// The reserved ROM quads 0 to 15 (uFork vm.md).
inline constexpr Word UNDEF = Word::rom(0x0);
inline constexpr Word NIL = Word::rom(0x1);
inline constexpr Word FALSE = Word::rom(0x2);
inline constexpr Word TRUE = Word::rom(0x3);
inline constexpr Word EMPTY_DQ = Word::rom(0x4);
inline constexpr Word TYPE_T = Word::rom(0x5);
inline constexpr Word FIXNUM_T = Word::rom(0x6);
inline constexpr Word SPONSOR_T = Word::rom(0x7);
inline constexpr Word ACTOR_T = Word::rom(0x8);
inline constexpr Word PROXY_T = Word::rom(0x9);
inline constexpr Word STUB_T = Word::rom(0xA);
inline constexpr Word INSTR_T = Word::rom(0xB);
inline constexpr Word PAIR_T = Word::rom(0xC);
inline constexpr Word DICT_T = Word::rom(0xD);
inline constexpr Word FWD_REF_T = Word::rom(0xE);
inline constexpr Word FREE_T = Word::rom(0xF);
inline constexpr Raw ROM_BASE_OFS = 0x10;  // ROM offsets below this are reserved

// The contents of the reserved ROM quads 0 to 15, as uFork core.rs builds
// them: the literals, the empty deque, and the types with their field counts.
[[nodiscard]] constexpr std::array<Quad, ROM_BASE_OFS> reserved_rom() noexcept {
    const auto type_t = [](Word n) { return Quad{TYPE_T, n, UNDEF, UNDEF}; };
    const Quad literal{UNDEF, UNDEF, UNDEF, UNDEF};
    return {
        literal,                        // #?
        literal,                        // #nil
        literal,                        // #f
        literal,                        // #t
        Quad{PAIR_T, NIL, NIL, UNDEF},  // EMPTY_DQ
        type_t(Word::from_fix(1)),      // #type_t
        type_t(UNDEF),                  // #fixnum_t
        type_t(Word::from_fix(3)),      // #sponsor_t
        type_t(Word::from_fix(2)),      // #actor_t
        type_t(Word::from_fix(2)),      // PROXY_T
        type_t(Word::from_fix(2)),      // STUB_T
        type_t(Word::from_fix(3)),      // #instr_t
        type_t(Word::from_fix(2)),      // #pair_t
        type_t(Word::from_fix(3)),      // #dict_t
        type_t(Word::from_fix(-1)),     // FWD_REF_T
        type_t(Word::from_fix(0)),      // FREE_T
    };
}

// Op-codes, the X field of an instruction (uFork any.rs).
enum class Op : Num {
    debug = 0x00,
    jump = 0x01,
    push = 0x02,
    if_ = 0x03,
    typeq = 0x05,
    eq = 0x06,
    assert_ = 0x07,
    sponsor = 0x08,
    actor = 0x09,
    dict = 0x0A,
    deque = 0x0B,
    alu = 0x0D,
    cmp = 0x0E,
    end = 0x0F,
    quad = 0x10,
    pair = 0x11,
    part = 0x12,
    nth = 0x13,
    pick = 0x14,
    roll = 0x15,
    dup = 0x16,
    drop = 0x17,
    msg = 0x18,
    state = 0x19,
};

// Qualifiers of the qualified op-codes (base §4.1, uFork any.rs).
enum class DictOp : Num { has = 0, get = 1, add = 2, set = 3, del = 4 };
enum class DequeOp : Num { new_ = 0, empty = 1, push = 2, pop = 3, put = 4, pull = 5, len = 6 };
enum class AluOp : Num {
    not_ = 0,
    and_ = 1,
    or_ = 2,
    xor_ = 3,
    add = 4,
    sub = 5,
    mul = 6,
    div = 7,
    lsl = 8,
    lsr = 9,
    asr = 10,
    rol = 11,
    ror = 12,
};
enum class CmpOp : Num { eq = 0, ge = 1, gt = 2, lt = 3, le = 4, ne = 5 };
enum class ActorOp : Num { send = 0, post = 1, create = 2, become = 3, self = 4 };
enum class EndOp : Num { abort = -1, stop = 0, commit = 1 };
enum class SponsorOp : Num {
    new_ = 0,
    memory = 1,
    events = 2,
    cycles = 3,
    reclaim = 4,
    start = 5,
    stop = 6,
};

}  // namespace ufork
