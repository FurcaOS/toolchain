#include "ufork/cli/report.hpp"

#include <array>
#include <cstdio>

#include "ufork/core/printer.hpp"

namespace ufork::cli {

namespace {

std::string hex3(std::uint64_t v) {
    std::array<char, 24> buf{};
    std::snprintf(buf.data(), buf.size(), "0x%03llx", static_cast<unsigned long long>(v));
    return buf.data();
}

}  // namespace

std::string abort_report(const Machine& m, const Loader& loader, const Audit& audit) {
    if (audit.error != E_ABORT) return "abort: " + std::string(error_name(audit.error));
    const Word reason = audit.reason;
    if (m.typeq(PAIR_T, reason)) {
        const Word kind = m.car(reason);
        const Word site = m.cdr(reason);
        if (const auto name = atom_name(m, kind); name && site.is_rom()) {
            std::string line = "abort: #" + *name + " at " + format_address(site);
            if (const LoadedFile* f = loader.file_at(site)) {
                const std::uint64_t offset = (site.ofs() - f->base) * 32;
                line += " (" + f->name + " + " + hex3(offset);
                if (const auto hit = f->symbols.nearest(offset)) {
                    line += ", in " + hit->name + " + " + hex3(hit->offset);
                }
                line += ')';
            }
            return line;
        }
    }
    return "abort: " + format_value(m, reason);
}

}  // namespace ufork::cli
