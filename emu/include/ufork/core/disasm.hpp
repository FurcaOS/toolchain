// The disassembly of instruction quads, in the notation of uFork's
// assembler: `push +1`, `msg 0`, `if ^0020`, `alu add`, `end commit`.
#pragma once

#include <string>

#include "ufork/core/machine.hpp"

namespace ufork {

// The instruction at `ip`, or `<not an instruction>` and `<illegal op>`
// for a quad that does not decode.
[[nodiscard]] std::string disassemble(const Machine& m, Word ip);

// Up to `max` items from the top of the stack `sp`, top first, separated by
// spaces and followed by `...` if there are more; `empty` for no items.
[[nodiscard]] std::string format_stack(const Machine& m, Word sp, int max = 4);

// A trace line: the address, the disassembly and the top of the stack.
[[nodiscard]] std::string trace_line(const Machine& m, Word ip, Word sp);

}  // namespace ufork
