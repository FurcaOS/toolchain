// Abort reports (emulator design §10.3).
#pragma once

#include <string>

#include "ufork/core/machine.hpp"
#include "ufork/loader/loader.hpp"

namespace ufork::cli {

// One line, without the newline: "abort: " and the reason. A generated abort
// (base §8.7), the pair of an atom and a ROM pointer, names the kind and the
// site, with its file and offset and the nearest preceding symbol:
//   abort: #pattern at ^1006 (examples.hello + 0x0c0, in examples.hello::boot + 0x0c0)
[[nodiscard]] std::string abort_report(const Machine& m, const Loader& loader, const Audit& audit);

}  // namespace ufork::cli
