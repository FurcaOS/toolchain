// Native code kept in files between runs (emulator design §7.6, *Cache*).
//
// Loading native code means executing it on the host, so only files that
// nobody but the user can write are used, and only what the same build of the
// emulator made for exactly the same ROM.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <span>
#include <type_traits>
#include <vector>

#include "ufork/core/native.hpp"

namespace ufork::jit {

// The id that the linker made from the content of the running program, or of
// the library that holds this code: LC_UUID on macOS, the GNU build id on
// Linux. Empty if there is none.
[[nodiscard]] std::vector<std::byte> build_id();

struct CacheOptions {
    std::filesystem::path dir;
    // Directories that the program can write to: `dir` must be neither inside
    // one of them nor hold one.
    std::vector<std::filesystem::path> reachable;
    std::size_t code_limit = 0;  // Config::jit_code_limit
    std::vector<std::byte> build = build_id();
};

// A cache in the directory `dir`. When it cannot be trusted, the cache finds
// and writes nothing, and its report says why.
[[nodiscard]] std::unique_ptr<NativeCache> make_cache(const CacheOptions& options);

// The checksum of a cache file; `bytes` is a multiple of 8 long. Any single
// changed word changes it.
[[nodiscard]] std::uint64_t checksum(std::span<const std::byte> bytes, std::uint64_t seed) noexcept;

// How a cache file begins; the ROM, the ranges, the entries, the code and the
// costs follow, each padded to 8 bytes.
struct CacheHeader {
    static constexpr std::uint64_t MAGIC = 0x74696A6163727566;  // "furcajit"
    static constexpr std::uint64_t FORMAT = 1;
    std::uint64_t magic = MAGIC;
    std::uint64_t format = FORMAT;
    std::array<std::byte, 32> build{};
    std::uint64_t code_limit = 0;
    std::uint64_t rom = 0;       // quads
    std::uint64_t ranges = 0;    // of loaded files
    std::uint64_t entries = 0;   // of the machine's table
    std::uint64_t code = 0;      // instructions
    std::uint64_t costs = 0;     // bytes
    std::uint64_t checksum = 0;  // of the whole file, with 0 here
};
static_assert(sizeof(CacheHeader) == 104 && std::is_trivially_copyable_v<CacheHeader>);

}  // namespace ufork::jit
