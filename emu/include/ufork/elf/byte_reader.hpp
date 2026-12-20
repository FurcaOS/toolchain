// Checked reads from an untrusted file (emulator design §3.3).
#pragma once

#include <bit>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <expected>
#include <span>
#include <string>
#include <type_traits>

#include "ufork/load_error.hpp"

namespace ufork::elf {

using Bytes = std::span<const std::byte>;

// True if [offset, offset + length) lies within a span of `size` bytes,
// without overflowing.
[[nodiscard]] constexpr bool in_bounds(std::uint64_t offset, std::uint64_t length,
                                       std::uint64_t size) noexcept {
    return offset <= size && length <= size - offset;
}

class ByteReader {
public:
    explicit ByteReader(Bytes bytes) noexcept : bytes_{bytes} {}

    [[nodiscard]] std::uint64_t size() const noexcept { return bytes_.size(); }
    [[nodiscard]] Bytes bytes() const noexcept { return bytes_; }

    // The bytes [offset, offset + length), or an error naming `what`.
    [[nodiscard]] std::expected<Bytes, LoadError> range(std::uint64_t offset, std::uint64_t length,
                                                        std::string_view what) const {
        if (!in_bounds(offset, length, size())) {
            return std::unexpected(
                LoadError{LoadErrorKind::truncated,
                          std::string{what} + " extends past the end of the file (" +
                              std::to_string(length) + " bytes at offset " +
                              std::to_string(offset) + ", file has " + std::to_string(size()) + ")",
                          offset});
        }
        return bytes_.subspan(static_cast<std::size_t>(offset), static_cast<std::size_t>(length));
    }

    // A little-endian unsigned integer at `offset`.
    template <typename T>
        requires std::is_unsigned_v<T>
    [[nodiscard]] std::expected<T, LoadError> read(std::uint64_t offset,
                                                   std::string_view what) const {
        auto r = range(offset, sizeof(T), what);
        if (!r) return std::unexpected(r.error());
        return load_le<T>(*r);
    }

    [[nodiscard]] auto u8(std::uint64_t offset, std::string_view what) const {
        return read<std::uint8_t>(offset, what);
    }
    [[nodiscard]] auto u16(std::uint64_t offset, std::string_view what) const {
        return read<std::uint16_t>(offset, what);
    }
    [[nodiscard]] auto u32(std::uint64_t offset, std::string_view what) const {
        return read<std::uint32_t>(offset, what);
    }
    [[nodiscard]] auto u64(std::uint64_t offset, std::string_view what) const {
        return read<std::uint64_t>(offset, what);
    }

    // A little-endian integer from the first sizeof(T) bytes of `b`, which
    // the caller has checked to be long enough.
    template <typename T>
        requires std::is_unsigned_v<T>
    [[nodiscard]] static T load_le(Bytes b) noexcept {
        T v{};
        std::memcpy(&v, b.data(), sizeof(T));
        if constexpr (std::endian::native == std::endian::big && sizeof(T) > 1) {
            v = std::byteswap(v);
        }
        return v;
    }

private:
    Bytes bytes_;
};

}  // namespace ufork::elf
