// The dynamic program `examples.hello` of addendum A §12: 13 quads of ROM
// linked at address 0, two atom relocations and 13 relative relocations.
#pragma once

#include "support/hello_image.hpp"
#include "ufork/elf/writer.hpp"

namespace test {

[[nodiscard]] inline std::vector<Quad> hello_program_rom() {
    const auto k = [](Raw i) { return Word::rom(i); };  // q_i, relative to 0
    return {
        instr(Op::msg, fix(0), k(1)),        // q0
        instr(Op::push, fix(0), k(2)),       // q1: debug_key
        instr(Op::dict, fix(1), k(3)),       // q2
        instr(Op::dup, fix(1), k(4)),        // q3
        instr(Op::typeq, ACTOR_T, k(5)),     // q4
        instr(Op::if_, k(8), k(6)),          // q5
        instr(Op::push, k(12), k(7)),        // q6: the reason
        instr(Op::end, fix(-1), UNDEF),      // q7
        instr(Op::push, Word{0}, k(9)),      // q8: #hello, by .rela.dyn
        instr(Op::roll, fix(2), k(10)),      // q9
        instr(Op::actor, fix(0), k(11)),     // q10
        instr(Op::end, fix(1), UNDEF),       // q11
        Quad{PAIR_T, Word{0}, k(6), UNDEF},  // the reason: #pattern by .rela.dyn
    };
}

[[nodiscard]] inline elf::DynamicSpec hello_program(bool with_debug = true) {
    using namespace ufork::elf;
    DynamicSpec spec;
    spec.rom = hello_program_rom();
    spec.entry = 0;
    spec.program = true;
    spec.dynsyms = {
        SymbolSpec{
            .name = "#hello", .bind = STB_GLOBAL, .type = STT_UFORK_ATOM, .shndx = SHN_UNDEF},
        SymbolSpec{
            .name = "#pattern", .bind = STB_GLOBAL, .type = STT_UFORK_ATOM, .shndx = SHN_UNDEF},
    };
    spec.rela = {
        RelaSpec{.offset = 0x110, .type = R_UFORK_VALUE64, .symbol = 1},
        RelaSpec{.offset = 0x188, .type = R_UFORK_VALUE64, .symbol = 2},
    };
    spec.relative = {0x18, 0x38, 0x58,  0x78,  0x98,  0xb0, 0xb8,
                     0xd0, 0xd8, 0x118, 0x138, 0x158, 0x190};
    spec.modules = {ModuleSpec{.name = "examples.hello"}};
    spec.devices = with_debug ? std::vector<std::int32_t>{0} : std::vector<std::int32_t>{};
    return spec;
}

}  // namespace test
