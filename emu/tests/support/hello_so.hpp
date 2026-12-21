// `examples.hello` as a dynamic program (addendum A §12): the 13 quads of
// .text.boot and the reason, linked at address 0, with the atoms #hello and
// #pattern left to the loader.
#pragma once

#include "support/hello_image.hpp"
#include "ufork/elf/writer.hpp"

namespace test {

inline constexpr Raw HELLO_SO_QUADS = 13;

[[nodiscard]] inline elf::DynamicSpec hello_so(bool with_debug = true) {
    using namespace ufork;
    const auto image = hello_rom();
    elf::DynamicSpec s;
    s.rom.assign(image.begin() + HELLO_BOOT, image.begin() + HELLO_BOOT + HELLO_SO_QUADS);
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#hello", .type = elf::STT_UFORK_ATOM});
    s.dynsyms.push_back(elf::SymbolSpec{.name = "#pattern", .type = elf::STT_UFORK_ATOM});
    for (Raw q = 0; q < HELLO_SO_QUADS; ++q) {
        for (std::size_t f = 0; f < 4; ++f) {
            Word& w = s.rom[q][f];
            if (!w.is_rom() || w.ofs() < ROM_BASE_OFS) continue;
            const std::uint64_t offset = q * 32 + f * 8;
            if (w.ofs() == HELLO_ATOM || w.ofs() == PATTERN_ATOM) {  // an atom: .rela.dyn
                s.rela.push_back(elf::RelaSpec{.offset = offset,
                                               .type = elf::R_UFORK_VALUE64,
                                               .symbol = w.ofs() == HELLO_ATOM ? 1u : 2u});
                w = Word::from_raw(0);
            } else {  // a quad of the file: relative to 0, .relr.dyn
                w = Word::rom(w.ofs() - HELLO_BOOT);
                s.relative.push_back(offset);
            }
        }
    }
    s.entry = 0;
    s.program = true;
    s.modules.push_back(elf::ModuleSpec{.name = "examples.hello", .exported = false});
    s.devices = with_debug ? std::vector<std::int32_t>{0} : std::vector<std::int32_t>{};
    s.symbols.push_back(
        elf::SymbolSpec{.name = "examples.hello::boot", .value = 0, .size = 12 * 32});
    return s;
}

}  // namespace test
