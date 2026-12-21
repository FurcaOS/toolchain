// Values in the notation of uFork's assembler, for the debug device, abort
// reports and traces: +42 and -3, #name for atoms, the reserved constants
// and types by name (#?, #nil, #t, #f, #pair_t, ...), pairs as lists
// (+1 +2 . +3), and other values by address: ^0017 for ROM, ^r0010 for RAM,
// @0010 for capabilities.
#pragma once

#include <optional>
#include <string>

#include "ufork/core/machine.hpp"

namespace ufork {

// The name of an atom (base §5.4): a quad whose type has one field and
// whose X is a non-empty list of code points.
[[nodiscard]] std::optional<std::string> atom_name(const Machine& m, Word w);

[[nodiscard]] std::string format_value(const Machine& m, Word w);

// The address notation alone: ^0017, ^r0010 or @0010.
[[nodiscard]] std::string format_address(Word w);

}  // namespace ufork
