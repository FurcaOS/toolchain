// The 64-bit image of `examples.hello` of base §10.4: 45 quads.
#pragma once

#include <string_view>
#include <vector>

#include "ufork/elf/writer.hpp"
#include "ufork/word.hpp"

namespace test {

using namespace ufork;

[[nodiscard]] inline Word op(Op o) {
    return fix(static_cast<Num>(o));
}
[[nodiscard]] inline Word at(Raw q) {
    return Word::rom(q);
}

[[nodiscard]] inline Quad instr(Op o, Word imm, Word next) {
    return Quad{INSTR_T, op(o), imm, next};
}

// The quads of an atom at ROM offset `at` (base §5.4): [symbol_t, name, #?, #?]
// followed by one pair per code point (ASCII names only).
inline void append_atom(std::vector<Quad>& rom, Raw at, std::string_view name, Word symbol_t) {
    rom.push_back(Quad{symbol_t, Word::rom(at + 1), UNDEF, UNDEF});
    for (std::size_t i = 0; i < name.size(); ++i) {
        const Word next = i + 1 < name.size() ? Word::rom(at + 2 + i) : NIL;
        rom.push_back(Quad{PAIR_T, fix(static_cast<unsigned char>(name[i])), next, UNDEF});
    }
}

// ROM addresses in the image.
inline constexpr Raw HELLO_ENTRY = 0x10;
inline constexpr Raw HELLO_BOOT = 0x11;    // q0
inline constexpr Raw HELLO_SITE = 0x17;    // q6, the site of the abort
inline constexpr Raw HELLO_REASON = 0x1D;  // [#pair_t, #pattern, ^0017, #?]
inline constexpr Raw HELLO_ATOM = 0x1E;    // #hello
inline constexpr Raw PATTERN_ATOM = 0x24;  // #pattern
inline constexpr Raw SYMBOL_T = 0x2C;      // #:symbol_t

[[nodiscard]] inline std::vector<Quad> hello_rom() {
    const auto r = reserved_rom();
    std::vector<Quad> rom(r.begin(), r.end());
    const auto k = [](Raw i) { return Word::rom(HELLO_BOOT + i); };        // q_i
    rom.push_back(instr(Op::dup, fix(0), k(0)));                           // ^0010 entry
    rom.push_back(instr(Op::msg, fix(0), k(1)));                           // q0
    rom.push_back(instr(Op::push, fix(0), k(2)));                          // q1: debug_key
    rom.push_back(instr(Op::dict, fix(1), k(3)));                          // q2: dict get
    rom.push_back(instr(Op::dup, fix(1), k(4)));                           // q3
    rom.push_back(instr(Op::typeq, ACTOR_T, k(5)));                        // q4
    rom.push_back(instr(Op::if_, k(8), k(6)));                             // q5
    rom.push_back(instr(Op::push, at(HELLO_REASON), k(7)));                // q6
    rom.push_back(instr(Op::end, fix(-1), UNDEF));                         // q7: end abort
    rom.push_back(instr(Op::push, at(HELLO_ATOM), k(9)));                  // q8
    rom.push_back(instr(Op::roll, fix(2), k(10)));                         // q9
    rom.push_back(instr(Op::actor, fix(0), k(11)));                        // q10: actor send
    rom.push_back(instr(Op::end, fix(1), UNDEF));                          // q11: end commit
    rom.push_back(Quad{PAIR_T, at(PATTERN_ATOM), at(HELLO_SITE), UNDEF});  // the reason
    append_atom(rom, HELLO_ATOM, "hello", at(SYMBOL_T));
    append_atom(rom, PATTERN_ATOM, "pattern", at(SYMBOL_T));
    rom.push_back(Quad{TYPE_T, fix(1), UNDEF, UNDEF});  // #:symbol_t
    return rom;
}

// The image, built with the debug device in its devices note, or with an
// empty devices note.
[[nodiscard]] inline elf::ImageSpec hello_image(bool with_debug = true, bool with_symbols = true) {
    elf::ImageSpec spec;
    spec.rom = hello_rom();
    spec.devices = with_debug ? std::vector<std::int32_t>{0} : std::vector<std::int32_t>{};
    if (with_symbols) {
        spec.symbols.push_back(elf::SymbolSpec{
            .name = "examples.hello::boot", .value = HELLO_BOOT * 32, .size = 12 * 32});
    }
    return spec;
}

}  // namespace test
