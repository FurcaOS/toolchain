// The random device, key 5 (uFork random_dev.md, wasm random_dev.rs): the
// request `customer` produces any fixnum, `customer,limit` one between 0 and
// limit, and `customer,a,b` one between a and b, inclusive.
#pragma once

#include <cstdint>
#include <memory>
#include <random>

#include "ufork/core/device.hpp"

namespace ufork::devices {

class RandomSource {
public:
    RandomSource() = default;
    virtual ~RandomSource() = default;
    RandomSource(const RandomSource&) = delete;
    RandomSource& operator=(const RandomSource&) = delete;
    RandomSource(RandomSource&&) = delete;
    RandomSource& operator=(RandomSource&&) = delete;
    [[nodiscard]] virtual std::uint64_t next() = 0;
};

// The host's secure generator: getrandom on Linux, arc4random_buf elsewhere.
class SecureRandom final : public RandomSource {
public:
    [[nodiscard]] std::uint64_t next() override;
};

// A seeded generator for deterministic mode; std::mt19937_64 gives the same
// sequence on every platform.
class SeededRandom final : public RandomSource {
public:
    explicit SeededRandom(std::uint64_t seed) : gen_{seed} {}
    [[nodiscard]] std::uint64_t next() override { return gen_(); }

private:
    std::mt19937_64 gen_;
};

// A value from `source` between `a` and `b` inclusive, without bias, and
// computed the same way on every platform.
[[nodiscard]] Num uniform(RandomSource& source, Num a, Num b);

class RandomDevice final : public Device {
public:
    explicit RandomDevice(std::unique_ptr<RandomSource> source) : source_{std::move(source)} {}

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;

private:
    std::unique_ptr<RandomSource> source_;
};

}  // namespace ufork::devices
