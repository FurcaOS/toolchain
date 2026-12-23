// Memory for native code that is never writable and executable at once for a
// thread (emulator design §7.6).
#pragma once

#include <cstddef>
#include <cstdint>
#include <expected>
#include <span>
#include <string>

// For functions that call generated code: UBSan looks for the type of a called
// function in front of its code, where generated code has none.
#ifdef __clang__
#define UFORK_CALLS_GENERATED_CODE __attribute__((no_sanitize("function")))
#else
#define UFORK_CALLS_GENERATED_CODE
#endif

namespace ufork::jit {

class CodeMemory {
public:
    // Reserves `bytes`, rounded up to whole pages; the reason if the host
    // refuses executable memory.
    [[nodiscard]] static std::expected<CodeMemory, std::string> create(std::size_t bytes);
    ~CodeMemory();
    CodeMemory(CodeMemory&& other) noexcept;
    CodeMemory& operator=(CodeMemory&& other) noexcept;
    CodeMemory(const CodeMemory&) = delete;
    CodeMemory& operator=(const CodeMemory&) = delete;

    // Copies instructions to `at`, a multiple of 4 bytes, and makes them
    // visible to instruction fetches. No code of this memory may be running.
    // False if the host does not let the memory change.
    [[nodiscard]] bool write(std::size_t at, std::span<const std::uint32_t> code) noexcept;

    [[nodiscard]] const std::byte* base() const noexcept { return base_; }
    [[nodiscard]] std::size_t size() const noexcept { return size_; }

private:
    CodeMemory(std::byte* base, std::size_t size, std::size_t page) noexcept
        : base_{base}, size_{size}, page_{page} {}
    std::byte* base_ = nullptr;
    std::size_t size_ = 0;
    std::size_t page_ = 0;
};

}  // namespace ufork::jit
