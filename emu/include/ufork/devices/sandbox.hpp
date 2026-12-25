// The directories that the file-system device may use (`--fs DIR`). Paths
// are walked one component at a time with openat(2) and O_NOFOLLOW, so that
// neither `..` nor a symbolic link leaves the directories, and no check is
// separated from the open that it guards.
#pragma once

#include <cstdint>
#include <expected>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace ufork::devices {

// An open file descriptor, closed when it goes out of scope.
class Fd {
public:
    Fd() = default;
    explicit Fd(int fd) noexcept : fd_{fd} {}
    Fd(Fd&& o) noexcept : fd_{o.release()} {}
    Fd& operator=(Fd&& o) noexcept;
    Fd(const Fd&) = delete;
    Fd& operator=(const Fd&) = delete;
    ~Fd();

    [[nodiscard]] int get() const noexcept { return fd_; }
    [[nodiscard]] explicit operator bool() const noexcept { return fd_ >= 0; }
    int release() noexcept {
        const int f = fd_;
        fd_ = -1;
        return f;
    }

private:
    int fd_ = -1;
};

// Why a path was refused, or the errno of a failed system call.
struct PathError {
    int error = 0;  // an errno value
    std::string message;
};

class Sandbox {
public:
    // Opens the directories; a missing one is an error naming it.
    static std::expected<Sandbox, std::string> open(
        const std::vector<std::filesystem::path>& roots);

    // Opens the regular file at `path` for reading and writing, creating it
    // if asked to. Files named like those of the cache for native code
    // (`furca-*.jit*`) are refused.
    [[nodiscard]] std::expected<Fd, PathError> open_file(std::string_view path, bool create) const;
    // The size of the regular file at `path`, or nothing if it is missing.
    [[nodiscard]] std::expected<std::optional<std::uint64_t>, PathError> size(
        std::string_view path) const;

private:
    struct Root {
        std::string path;  // canonical, without a trailing slash
        Fd fd;
    };
    // The directory that holds the last component, and that component.
    struct Parent {
        Fd dir;
        std::string name;
    };
    [[nodiscard]] std::expected<Parent, PathError> walk(std::string_view path) const;

    std::vector<Root> roots_;
};

}  // namespace ufork::devices
