// Operating-system mode (emulator design §6, addendum A §10.1).
#include <system_error>

#include "ufork/loader/loader.hpp"

namespace ufork {

namespace {

std::unexpected<LoadError> fail(LoadErrorKind kind, std::string message,
                                std::optional<std::uint64_t> offset = std::nullopt) {
    return std::unexpected(LoadError{kind, std::move(message), offset});
}

}  // namespace

std::expected<std::filesystem::path, LoadError> Loader::find_library(
    const std::string& name) const {
    std::string searched;
    for (const auto& dir : options_.lib_path) {
        const auto path = dir / (name + ".so");
        std::error_code ec;
        if (std::filesystem::is_regular_file(path, ec)) return path;
        searched += (searched.empty() ? "" : ", ") + dir.string();
    }
    return fail(LoadErrorKind::library,
                "library " + name + " not found as " + name + ".so in " +
                    (searched.empty() ? std::string("no library directory") : searched));
}

std::optional<Word> Loader::atom(const std::string& name) const {
    const auto it = atoms_.find(name);
    if (it == atoms_.end()) return std::nullopt;
    return it->second;
}

}  // namespace ufork
