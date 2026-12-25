// Encodes the instructions of ARMv8.0-A that the JIT compiler uses, all in
// their 64-bit form, and resolves labels.
#pragma once

#include <bit>
#include <cstddef>
#include <cstdint>
#include <exception>
#include <optional>
#include <vector>

namespace ufork::jit::a64 {

using Code = std::uint32_t;

// A register: 0 to 30; 31 is the zero register or, for addresses and
// immediate arithmetic, the stack pointer.
struct Reg {
    std::uint32_t n;
    friend constexpr bool operator==(Reg, Reg) noexcept = default;
};
inline constexpr Reg XZR{31};
inline constexpr Reg SP{31};

enum class Cond : std::uint32_t {
    eq = 0,
    ne = 1,
    hs = 2,
    lo = 3,
    mi = 4,
    pl = 5,
    vs = 6,
    vc = 7,
    hi = 8,
    ls = 9,
    ge = 10,
    lt = 11,
    gt = 12,
    le = 13,
};
[[nodiscard]] constexpr Cond invert(Cond c) noexcept {
    return static_cast<Cond>(static_cast<std::uint32_t>(c) ^ 1U);
}

// Thrown for an operand that the instruction cannot hold; `what` is a literal.
class EncodingError : public std::exception {
public:
    explicit EncodingError(const char* what) noexcept : what_{what} {}
    [[nodiscard]] const char* what() const noexcept override { return what_; }

private:
    const char* what_;
};
// Thrown for code that is too large as a whole; a smaller piece may do.
class TooLarge : public EncodingError {
public:
    using EncodingError::EncodingError;
};
constexpr void require(bool ok, const char* what) {
    if (!ok) throw EncodingError{what};
}

// --- Constants and moves -----------------------------------------------------

// `shift` is 0, 16, 32 or 48.
constexpr Code movz(Reg d, std::uint32_t imm16, std::uint32_t shift = 0) {
    require(imm16 < 0x10000 && shift < 64 && shift % 16 == 0, "movz");
    return 0xD2800000U | (shift / 16) << 21 | imm16 << 5 | d.n;
}
constexpr Code movk(Reg d, std::uint32_t imm16, std::uint32_t shift = 0) {
    require(imm16 < 0x10000 && shift < 64 && shift % 16 == 0, "movk");
    return 0xF2800000U | (shift / 16) << 21 | imm16 << 5 | d.n;
}
constexpr Code movn(Reg d, std::uint32_t imm16, std::uint32_t shift = 0) {
    require(imm16 < 0x10000 && shift < 64 && shift % 16 == 0, "movn");
    return 0x92800000U | (shift / 16) << 21 | imm16 << 5 | d.n;
}

// --- Register operands, the second shifted left by `lsl` ----------------------

constexpr Code rrr(std::uint32_t op, Reg d, Reg n, Reg m, std::uint32_t lsl) {
    require(lsl < 64, "shifted register");
    return op | m.n << 16 | lsl << 10 | n.n << 5 | d.n;
}
constexpr Code add(Reg d, Reg n, Reg m, std::uint32_t lsl = 0) {
    return rrr(0x8B000000U, d, n, m, lsl);
}
constexpr Code sub(Reg d, Reg n, Reg m, std::uint32_t lsl = 0) {
    return rrr(0xCB000000U, d, n, m, lsl);
}
constexpr Code subs(Reg d, Reg n, Reg m, std::uint32_t lsl = 0) {
    return rrr(0xEB000000U, d, n, m, lsl);
}
constexpr Code cmp(Reg n, Reg m, std::uint32_t lsl = 0) {
    return subs(XZR, n, m, lsl);
}
constexpr Code and_(Reg d, Reg n, Reg m) {
    return rrr(0x8A000000U, d, n, m, 0);
}
constexpr Code orr(Reg d, Reg n, Reg m, std::uint32_t lsl = 0) {
    return rrr(0xAA000000U, d, n, m, lsl);
}
constexpr Code eor(Reg d, Reg n, Reg m) {
    return rrr(0xCA000000U, d, n, m, 0);
}
constexpr Code mov(Reg d, Reg m) {
    return orr(d, XZR, m);
}
constexpr Code sdiv(Reg d, Reg n, Reg m) {
    return rrr(0x9AC00C00U, d, n, m, 0);
}
constexpr Code lslv(Reg d, Reg n, Reg m) {
    return rrr(0x9AC02000U, d, n, m, 0);
}
constexpr Code lsrv(Reg d, Reg n, Reg m) {
    return rrr(0x9AC02400U, d, n, m, 0);
}
constexpr Code asrv(Reg d, Reg n, Reg m) {
    return rrr(0x9AC02800U, d, n, m, 0);
}
// a + n * m and a - n * m
constexpr Code madd(Reg d, Reg n, Reg m, Reg a) {
    return 0x9B000000U | m.n << 16 | a.n << 10 | n.n << 5 | d.n;
}
constexpr Code msub(Reg d, Reg n, Reg m, Reg a) {
    return 0x9B008000U | m.n << 16 | a.n << 10 | n.n << 5 | d.n;
}
constexpr Code mul(Reg d, Reg n, Reg m) {
    return madd(d, n, m, XZR);
}

// --- Immediate operands ---------------------------------------------------------

constexpr Code imm12(std::uint32_t op, Reg d, Reg n, std::uint32_t imm) {
    require(imm < 4096, "12-bit immediate");
    return op | imm << 10 | n.n << 5 | d.n;
}
constexpr Code add(Reg d, Reg n, std::uint32_t imm) {
    return imm12(0x91000000U, d, n, imm);
}
constexpr Code sub(Reg d, Reg n, std::uint32_t imm) {
    return imm12(0xD1000000U, d, n, imm);
}
constexpr Code cmp(Reg n, std::uint32_t imm) {
    return imm12(0xF1000000U, XZR, n, imm);
}

// The fields N:immr:imms of a bitmask immediate that is a single run of ones,
// which may wrap around; nothing for other values.
constexpr std::optional<std::uint32_t> bitmask(std::uint64_t v) noexcept {
    if (v == 0 || v == ~std::uint64_t{0}) return std::nullopt;
    const int ones = std::popcount(v);
    // Rotate so that the run starts at bit 0.
    for (int r = 0; r < 64; ++r) {
        if (std::rotl(v, r) == (~std::uint64_t{0} >> (64 - ones))) {
            return 1U << 12 | static_cast<std::uint32_t>(r) << 6 |
                   static_cast<std::uint32_t>(ones - 1);
        }
    }
    return std::nullopt;
}
constexpr Code logic_imm(std::uint32_t op, Reg d, Reg n, std::uint64_t v) {
    const auto fields = bitmask(v);
    require(fields.has_value(), "bitmask immediate");
    return op | fields.value_or(0) << 10 | n.n << 5 | d.n;
}
constexpr Code and_(Reg d, Reg n, std::uint64_t v) {
    return logic_imm(0x92000000U, d, n, v);
}
constexpr Code orr(Reg d, Reg n, std::uint64_t v) {
    return logic_imm(0xB2000000U, d, n, v);
}
constexpr Code eor(Reg d, Reg n, std::uint64_t v) {
    return logic_imm(0xD2000000U, d, n, v);
}
constexpr Code tst(Reg n, std::uint64_t v) {
    return logic_imm(0xF2000000U, XZR, n, v);
}

// `width` bits of n from bit `lsb`, zero- or sign-extended.
constexpr Code ubfx(Reg d, Reg n, std::uint32_t lsb, std::uint32_t width) {
    require(width > 0 && lsb + width <= 64, "ubfx");
    return 0xD3400000U | lsb << 16 | (lsb + width - 1) << 10 | n.n << 5 | d.n;
}
constexpr Code sbfx(Reg d, Reg n, std::uint32_t lsb, std::uint32_t width) {
    require(width > 0 && lsb + width <= 64, "sbfx");
    return 0x93400000U | lsb << 16 | (lsb + width - 1) << 10 | n.n << 5 | d.n;
}
constexpr Code lsr(Reg d, Reg n, std::uint32_t k) {
    return ubfx(d, n, k, 64 - k);
}
constexpr Code asr(Reg d, Reg n, std::uint32_t k) {
    return sbfx(d, n, k, 64 - k);
}
constexpr Code lsl(Reg d, Reg n, std::uint32_t k) {
    require(k < 64, "lsl");
    return 0xD3400000U | ((64 - k) % 64) << 16 | (63 - k) << 10 | n.n << 5 | d.n;
}

// --- Conditions -----------------------------------------------------------------

// c ? n : m, and c ? n : m + 1
constexpr Code csel(Reg d, Reg n, Reg m, Cond c) {
    return 0x9A800000U | m.n << 16 | static_cast<std::uint32_t>(c) << 12 | n.n << 5 | d.n;
}
constexpr Code csinc(Reg d, Reg n, Reg m, Cond c) {
    return 0x9A800400U | m.n << 16 | static_cast<std::uint32_t>(c) << 12 | n.n << 5 | d.n;
}
constexpr Code cset(Reg d, Cond c) {
    return csinc(d, XZR, XZR, invert(c));
}

// --- Memory -----------------------------------------------------------------------

// Offsets in bytes: multiples of 8, up to 32760 for one register and from
// -512 to 504 for a pair.
constexpr Code ldr(Reg t, Reg n, std::uint32_t ofs = 0) {
    require(ofs % 8 == 0 && ofs <= 32760, "ldr");
    return 0xF9400000U | (ofs / 8) << 10 | n.n << 5 | t.n;
}
constexpr Code str(Reg t, Reg n, std::uint32_t ofs = 0) {
    require(ofs % 8 == 0 && ofs <= 32760, "str");
    return 0xF9000000U | (ofs / 8) << 10 | n.n << 5 | t.n;
}
constexpr Code ldr(Reg t, Reg n, Reg m) {
    return 0xF8606800U | m.n << 16 | n.n << 5 | t.n;
}
constexpr Code pair(std::uint32_t op, Reg t, Reg u, Reg n, std::int32_t ofs) {
    require(ofs % 8 == 0 && ofs >= -512 && ofs <= 504, "register pair");
    return op | (static_cast<std::uint32_t>(ofs / 8) & 0x7FU) << 15 | u.n << 10 | n.n << 5 | t.n;
}
constexpr Code ldp(Reg t, Reg u, Reg n, std::int32_t ofs = 0) {
    return pair(0xA9400000U, t, u, n, ofs);
}
constexpr Code stp(Reg t, Reg u, Reg n, std::int32_t ofs = 0) {
    return pair(0xA9000000U, t, u, n, ofs);
}

// --- Branches: offsets in instructions ----------------------------------------------

constexpr std::uint32_t signed_field(std::int64_t v, int bits, const char* what) {
    const std::int64_t limit = std::int64_t{1} << (bits - 1);
    require(v >= -limit && v < limit, what);
    return static_cast<std::uint32_t>(v) & ((1U << bits) - 1);
}
constexpr Code b(std::int64_t ofs) {
    return 0x14000000U | signed_field(ofs, 26, "b");
}
constexpr Code bl(std::int64_t ofs) {
    return 0x94000000U | signed_field(ofs, 26, "bl");
}
constexpr Code b(Cond c, std::int64_t ofs) {
    return 0x54000000U | signed_field(ofs, 19, "b.cond") << 5 | static_cast<std::uint32_t>(c);
}
constexpr Code cbz(Reg t, std::int64_t ofs) {
    return 0xB4000000U | signed_field(ofs, 19, "cbz") << 5 | t.n;
}
constexpr Code cbnz(Reg t, std::int64_t ofs) {
    return 0xB5000000U | signed_field(ofs, 19, "cbnz") << 5 | t.n;
}
constexpr Code tbz(Reg t, std::uint32_t bit, std::int64_t ofs) {
    require(bit < 64, "tbz");
    return 0x36000000U | (bit >> 5) << 31 | (bit & 31U) << 19 | signed_field(ofs, 14, "tbz") << 5 |
           t.n;
}
constexpr Code tbnz(Reg t, std::uint32_t bit, std::int64_t ofs) {
    return tbz(t, bit, ofs) | 0x01000000U;
}
constexpr Code br(Reg n) {
    return 0xD61F0000U | n.n << 5;
}
constexpr Code blr(Reg n) {
    return 0xD63F0000U | n.n << 5;
}
constexpr Code ret() {
    return 0xD65F03C0U;
}
constexpr Code brk(std::uint32_t imm16) {
    return 0xD4200000U | imm16 << 5;
}
inline constexpr Code NOP = 0xD503201FU;

// --- Code with labels ---------------------------------------------------------------

struct Label {
    std::size_t id;
};

// A growing piece of code. Branches to labels are written with the offset 0
// and completed by finish().
class Assembler {
public:
    void emit(Code c) { code_.push_back(c); }
    [[nodiscard]] std::size_t size() const noexcept { return code_.size(); }
    [[nodiscard]] Code& at(std::size_t i) { return code_.at(i); }

    [[nodiscard]] Label make_label() {
        labels_.push_back(UNBOUND);
        return Label{labels_.size() - 1};
    }
    [[nodiscard]] Label here() {
        const Label l = make_label();
        bind(l);
        return l;
    }
    void bind(Label l) {
        require(labels_.at(l.id) == UNBOUND, "label bound twice");
        labels_[l.id] = static_cast<std::int64_t>(code_.size());
    }
    // A label at an absolute position, in instructions relative to this code.
    [[nodiscard]] Label external(std::int64_t position) {
        labels_.push_back(position);
        return Label{labels_.size() - 1};
    }
    // Emits a branch made with offset 0 whose target is `l`.
    void branch(Code c, Label l) {
        fixups_.push_back({code_.size(), l.id});
        code_.push_back(c);
    }

    // Everything emitted after `mark()` can be taken back with `rewind()`,
    // except for labels, which must not have been bound since.
    struct Mark {
        std::size_t code;
        std::size_t fixups;
    };
    [[nodiscard]] Mark mark() const noexcept { return {code_.size(), fixups_.size()}; }
    void rewind(const Mark& m) {
        code_.resize(m.code);
        fixups_.resize(m.fixups);
    }

    // The code with all branches resolved; throws if one is out of range.
    [[nodiscard]] const std::vector<Code>& finish() {
        for (const Fixup& f : fixups_) {
            const std::int64_t to = labels_.at(f.label);
            require(to != UNBOUND, "label not bound");
            const std::int64_t ofs = to - static_cast<std::int64_t>(f.at);
            Code& c = code_[f.at];
            try {
                if ((c & 0x7C000000U) == 0x14000000U) {
                    c |= signed_field(ofs, 26, "b");
                } else if ((c & 0x7E000000U) == 0x36000000U) {
                    c |= signed_field(ofs, 14, "tbz") << 5;
                } else {
                    c |= signed_field(ofs, 19, "b.cond") << 5;
                }
            } catch (const EncodingError& e) {
                throw TooLarge{e.what()};
            }
        }
        fixups_.clear();
        return code_;
    }

private:
    static constexpr std::int64_t UNBOUND = INT64_MIN;
    struct Fixup {
        std::size_t at;
        std::size_t label;
    };
    std::vector<Code> code_;
    std::vector<std::int64_t> labels_;
    std::vector<Fixup> fixups_;
};

}  // namespace ufork::jit::a64
