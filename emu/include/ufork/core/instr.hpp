// Decoding of instruction quads (base §4.1, uFork core.rs perform_op).
//
// Operands are whole fixnums: a qualified op-code compares Y with its
// qualifier, so `end abort` is the fixnum −1. Index operands are checked by
// the instruction itself (−32 to 31), as core.rs does.
#pragma once

#include <expected>

#include "ufork/error.hpp"
#include "ufork/word.hpp"

namespace ufork {

struct Instr {
    Op op = Op::debug;
    Word imm = UNDEF;   // the Y field: immediate value, qualifier, index or branch
    Word next = UNDEF;  // the Z field: the instruction that follows
};

// An entry of the decoded-instruction cache (emulator design §7.5): the
// instruction of one ROM quad, decoded on its first execution, with room for
// the native code of a JIT compiler.
struct DecodedInstr {
    Instr in;
    const void* native = nullptr;  // the native code of the unit that starts here
    std::uint32_t entries = 0;     // how often it was reached as an entry point
    std::uint16_t retreats = 0;    // how often native code gave up because of it
    std::uint16_t min_steps = 0;   // the instructions of its shortest path
    bool valid = false;
    bool no_native = false;  // not to be compiled (again)
};

[[nodiscard]] constexpr bool is_op(Num n) noexcept {
    return (n >= 0x00 && n <= 0x03) || (n >= 0x05 && n <= 0x0B) || (n >= 0x0D && n <= 0x19);
}

// E_NOT_EXE for a quad that is not an instruction, E_BOUNDS for an unknown
// op-code (core.rs: "illegal instruction").
[[nodiscard]] constexpr std::expected<Instr, Error> decode(const Quad& q) noexcept {
    if (q[T] != INSTR_T) return std::unexpected(E_NOT_EXE);
    if (!q[X].is_fix() || !is_op(q[X].fix())) return std::unexpected(E_BOUNDS);
    return Instr{static_cast<Op>(q[X].fix()), q[Y], q[Z]};
}

// The qualifier in an operand, if it is the fixnum of one.
template <typename Q>
[[nodiscard]] constexpr bool is_qualifier(Word imm, Q q) noexcept {
    return imm == fix(static_cast<Num>(q));
}

}  // namespace ufork
