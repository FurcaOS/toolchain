// A cache of native code in memory, for tests of machines without files.
#pragma once

#include <algorithm>
#include <memory>
#include <vector>

#include "ufork/core/machine.hpp"

namespace test {

using namespace ufork;

struct Stored {
    std::vector<Quad> rom;
    std::vector<std::uint32_t> code;
    std::vector<NativeEntry> entries;
    std::vector<std::uint8_t> costs;
    [[nodiscard]] NativeSnapshot snapshot() const {
        return {.code = code, .entries = entries, .costs = costs};
    }
};

class MemoryCache final : public NativeCache {
public:
    explicit MemoryCache(std::shared_ptr<Stored> s) : s_{std::move(s)} {}
    void load(std::span<const Quad> rom, std::span<const RomRange>,
              const std::function<bool(const NativeSnapshot&)>& take) override {
        if (s_->code.empty() || !std::ranges::equal(rom, s_->rom)) return;
        if (!take(s_->snapshot())) return;
        report_.units_loaded = std::ranges::count_if(s_->entries, [](auto& e) { return e.code; });
    }
    void save(std::span<const Quad> rom, std::span<const RomRange>,
              const NativeSnapshot& n) override {
        s_->rom.assign(rom.begin(), rom.end());
        s_->code.assign(n.code.begin(), n.code.end());
        s_->entries.assign(n.entries.begin(), n.entries.end());
        s_->costs.assign(n.costs.begin(), n.costs.end());
    }
    [[nodiscard]] const Report& report() const noexcept override { return report_; }

private:
    std::shared_ptr<Stored> s_;
    Report report_;
};

}  // namespace test
