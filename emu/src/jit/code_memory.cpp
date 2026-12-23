#include "ufork/jit/code_memory.hpp"

#include <pthread.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <system_error>
#include <utility>

namespace ufork::jit {

std::expected<CodeMemory, std::string> CodeMemory::create(std::size_t bytes) {
    const auto page = static_cast<std::size_t>(::sysconf(_SC_PAGESIZE));
    const std::size_t size = std::max(page, (bytes + page - 1) / page * page);
#ifdef __APPLE__
    constexpr int PROT = PROT_READ | PROT_WRITE | PROT_EXEC;  // see write()
    constexpr int FLAGS = MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT;
#else
    constexpr int PROT = PROT_READ | PROT_WRITE;
    constexpr int FLAGS = MAP_PRIVATE | MAP_ANONYMOUS;
#endif
    void* p = ::mmap(nullptr, size, PROT, FLAGS, -1, 0);
    if (p == MAP_FAILED) return std::unexpected(std::generic_category().message(errno));
    CodeMemory memory{static_cast<std::byte*>(p), size, page};
#ifndef __APPLE__
    // Some hosts allow the mapping but not that it becomes executable.
    if (::mprotect(p, size, PROT_READ | PROT_EXEC) != 0) {
        return std::unexpected(std::generic_category().message(errno));
    }
#endif
    return memory;
}

CodeMemory::~CodeMemory() {
    if (base_ != nullptr) ::munmap(base_, size_);
}

CodeMemory::CodeMemory(CodeMemory&& other) noexcept
    : base_{std::exchange(other.base_, nullptr)},
      size_{std::exchange(other.size_, 0)},
      page_{other.page_} {}

CodeMemory& CodeMemory::operator=(CodeMemory&& other) noexcept {
    std::swap(base_, other.base_);
    std::swap(size_, other.size_);
    std::swap(page_, other.page_);
    return *this;
}

bool CodeMemory::write(std::size_t at, std::span<const std::uint32_t> code) noexcept {
    const std::size_t bytes = code.size_bytes();
    if (at > size_ || bytes > size_ - at) return false;
#ifdef __APPLE__
    // MAP_JIT memory is writable or executable per thread.
    ::pthread_jit_write_protect_np(0);
    std::memcpy(base_ + at, code.data(), bytes);
    ::pthread_jit_write_protect_np(1);
#else
    const std::size_t first = at / page_ * page_;
    const std::size_t length = (at + bytes + page_ - 1) / page_ * page_ - first;
    if (::mprotect(base_ + first, length, PROT_READ | PROT_WRITE) != 0) return false;
    std::memcpy(base_ + at, code.data(), bytes);
    if (::mprotect(base_ + first, length, PROT_READ | PROT_EXEC) != 0) return false;
#endif
    // Instruction and data caches are separate on ARM.
    auto* begin = reinterpret_cast<char*>(base_ + at);  // NOLINT(*-reinterpret-cast)
    __builtin___clear_cache(begin, begin + bytes);
    return true;
}

}  // namespace ufork::jit
