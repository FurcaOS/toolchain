// A library with one protocol of three members, and a program that sends
// the list of their tags to the debug device.
#pragma once

#include "support/shared_objects.hpp"

namespace test {

[[nodiscard]] inline ufork::elf::Hash cell_interface() {
    ufork::elf::Hash h{};
    h.fill(std::byte{0x5c});
    return h;
}

// examples.cell: the protocol Cell with get, set and cas.
[[nodiscard]] inline ufork::elf::DynamicSpec protocol_library() {
    using namespace ufork;
    auto s = library("examples.cell", 1);
    s.modules.push_back(
        elf::ModuleSpec{.name = "examples.cell", .interface = cell_interface(), .exported = true});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "examples.cell::Cell#tags",
                                        .size = 3,
                                        .bind = elf::STB_GLOBAL,
                                        .type = elf::STT_UFORK_TAGS,
                                        .shndx = elf::SHN_UFORK_TAGS});
    return s;
}

// Sends (get set cas), the three tags, to the debug device.
[[nodiscard]] inline ufork::elf::DynamicSpec protocol_user() {
    using namespace ufork;
    const auto op = [](Op o) { return fix(static_cast<Num>(o)); };
    elf::DynamicSpec s;
    s.rom = {
        Quad{INSTR_T, op(Op::push), NIL, Word::rom(1)},                // q0
        Quad{INSTR_T, op(Op::push), Word::from_raw(0), Word::rom(2)},  // q1: cas
        Quad{INSTR_T, op(Op::push), Word::from_raw(0), Word::rom(3)},  // q2: set
        Quad{INSTR_T, op(Op::push), Word::from_raw(0), Word::rom(4)},  // q3: get
        Quad{INSTR_T, op(Op::pair), fix(3), Word::rom(5)},             // q4
        Quad{INSTR_T, op(Op::msg), fix(0), Word::rom(6)},              // q5
        Quad{INSTR_T, op(Op::push), fix(0), Word::rom(7)},             // q6: debug_key
        Quad{INSTR_T, op(Op::dict), fix(1), Word::rom(8)},             // q7: dict get
        Quad{INSTR_T, op(Op::actor), fix(0), Word::rom(9)},            // q8: actor send
        Quad{INSTR_T, op(Op::end), fix(1), UNDEF},                     // q9: end commit
    };
    for (std::uint64_t q = 0; q < 9; ++q)
        s.relative.push_back(q * 32 + 24);
    s.dynsyms.push_back(elf::SymbolSpec{
        .name = "examples.cell::Cell#tags", .type = elf::STT_NOTYPE, .shndx = elf::SHN_UNDEF});
    for (std::int64_t member = 0; member < 3; ++member) {
        s.rela.push_back(elf::RelaSpec{.offset = static_cast<std::uint64_t>((3 - member) * 32 + 16),
                                       .type = elf::R_UFORK_TAG64,
                                       .symbol = 1,
                                       .addend = member});
    }
    s.program = true;
    s.needed = {"examples.cell"};
    s.needed_modules.push_back(
        elf::NeededSpec{.name = "examples.cell", .library = 0, .interface = cell_interface()});
    s.devices = std::vector<std::int32_t>{0};
    return s;
}

}  // namespace test
