// Errors of reading and loading files (emulator design §3.3: load errors are
// values, returned in std::expected).
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace ufork {

enum class LoadErrorKind {
    truncated,   // a structure lies outside the file
    header,      // the ELF header does not describe a uFork file of ours
    segment,     // program headers and segments
    note,        // notes
    dynamic,     // the dynamic section and the tables it points to
    symbol,      // symbol tables and symbol resolution
    relocation,  // relocations
    word,        // a word of ROM that cannot be in a file
    target,      // the file does not fit the machine (machine, capacity, devices)
    rom,         // ROM is exhausted or already taken
    library,     // finding and linking libraries
    module,      // modules and interface hashes
    tags,        // tag blocks
};

[[nodiscard]] constexpr std::string_view kind_name(LoadErrorKind k) noexcept {
    switch (k) {
        case LoadErrorKind::truncated:
            return "truncated";
        case LoadErrorKind::header:
            return "header";
        case LoadErrorKind::segment:
            return "segment";
        case LoadErrorKind::note:
            return "note";
        case LoadErrorKind::dynamic:
            return "dynamic";
        case LoadErrorKind::symbol:
            return "symbol";
        case LoadErrorKind::relocation:
            return "relocation";
        case LoadErrorKind::word:
            return "word";
        case LoadErrorKind::target:
            return "target";
        case LoadErrorKind::rom:
            return "rom";
        case LoadErrorKind::library:
            return "library";
        case LoadErrorKind::module:
            return "module";
        case LoadErrorKind::tags:
            return "tags";
    }
    return "?";
}

struct LoadError {
    LoadErrorKind kind;
    std::string message;
    std::optional<std::uint64_t> offset;  // the file offset concerned, if any

    // "message", or "offset 0x80: message".
    [[nodiscard]] std::string to_string() const;
};

}  // namespace ufork
