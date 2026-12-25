#include "ufork/devices/sandbox.hpp"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>

#include <cerrno>
#include <cstring>

namespace ufork::devices {

Fd& Fd::operator=(Fd&& o) noexcept {
    if (this != &o) {
        if (fd_ >= 0) ::close(fd_);
        fd_ = o.release();
    }
    return *this;
}

Fd::~Fd() {
    if (fd_ >= 0) ::close(fd_);
}

namespace {

PathError refuse(std::string message) {
    return PathError{EACCES, std::move(message)};
}

PathError system_error(int e, const std::string& what) {
    return PathError{e, what + ": " + std::strerror(e)};
}

std::vector<std::string> split(std::string_view path) {
    std::vector<std::string> parts;
    std::size_t start = 0;
    while (start <= path.size()) {
        const std::size_t end = std::min(path.find('/', start), path.size());
        parts.emplace_back(path.substr(start, end - start));
        start = end + 1;
    }
    return parts;
}

// Whether a file of this name could be one that a later run with --jit-cache
// loads native code from, or one that becomes it: `furca-*.jit*`. File systems
// may ignore case, and some characters outside ASCII, so these are left out.
bool is_native_code(std::string_view name) {
    std::string plain;
    for (const char c : name) {
        if (static_cast<unsigned char>(c) >= 0x80) continue;
        plain += c >= 'A' && c <= 'Z' ? static_cast<char>(c - 'A' + 'a') : c;
    }
    return plain.starts_with("furca-") && plain.find(".jit") != std::string::npos;
}

}  // namespace

std::expected<Sandbox, std::string> Sandbox::open(const std::vector<std::filesystem::path>& roots) {
    Sandbox s;
    for (const auto& r : roots) {
        std::error_code ec;
        const auto canonical = std::filesystem::canonical(r, ec);
        if (ec || !std::filesystem::is_directory(canonical, ec)) {
            return std::unexpected(r.string() + " is not a directory");
        }
        Fd fd{::open(canonical.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC)};
        if (!fd) return std::unexpected(r.string() + ": " + std::strerror(errno));
        std::string p = canonical.string();
        while (p.size() > 1 && p.back() == '/')
            p.pop_back();
        s.roots_.push_back(Root{std::move(p), std::move(fd)});
    }
    return s;
}

// A relative path starts at the first directory; an absolute one must
// begin with one of them. Each directory component is opened without
// following links; `.` stays, `..` goes back up but never above the start.
std::expected<Sandbox::Parent, PathError> Sandbox::walk(std::string_view path) const {
    if (roots_.empty()) return std::unexpected(refuse("no directory is open to programs"));
    if (path.empty()) return std::unexpected(refuse("the path is empty"));
    if (path.find('\0') != std::string_view::npos) {
        return std::unexpected(refuse("the path contains NUL"));
    }
    const Root* root = &roots_.front();
    std::string_view rest = path;
    if (path.front() == '/') {
        root = nullptr;
        for (const Root& r : roots_) {
            const std::string_view rp = r.path;
            if (path.starts_with(rp) && (path.size() == rp.size() || path[rp.size()] == '/')) {
                root = &r;
                rest = path.substr(std::min(path.size(), rp.size() + 1));
                break;
            }
        }
        if (root == nullptr) {
            return std::unexpected(
                refuse(std::string{path} + " is outside the directories open to programs"));
        }
    }
    std::vector<std::string> parts = split(rest);
    if (parts.empty() || parts.back().empty() || parts.back() == "." || parts.back() == "..") {
        return std::unexpected(refuse(std::string{path} + " does not name a file"));
    }
    const std::string name = parts.back();
    parts.pop_back();
    std::vector<Fd> stack;
    const auto current = [&] { return stack.empty() ? root->fd.get() : stack.back().get(); };
    for (const std::string& c : parts) {
        if (c.empty())
            return std::unexpected(refuse(std::string{path} + " has an empty component"));
        if (c == ".") continue;
        if (c == "..") {
            if (stack.empty()) {
                return std::unexpected(
                    refuse(std::string{path} + " leaves the directories open to programs"));
            }
            stack.pop_back();
            continue;
        }
        Fd next{::openat(current(), c.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)};
        if (!next) return std::unexpected(system_error(errno, std::string{path}));
        stack.push_back(std::move(next));
    }
    Fd dir{::dup(current())};
    if (!dir) return std::unexpected(system_error(errno, std::string{path}));
    return Parent{std::move(dir), name};
}

std::expected<Fd, PathError> Sandbox::open_file(std::string_view path, bool create) const {
    auto parent = walk(path);
    if (!parent) return std::unexpected(parent.error());
    // Such a file runs on the host, outside the machine. The cache cannot
    // tell later that a program could reach its directory in this run.
    if (is_native_code(parent->name)) {
        return std::unexpected(refuse(std::string{path} + " is reserved for native code"));
    }
    const int flags = O_RDWR | O_NOFOLLOW | O_CLOEXEC | (create ? O_CREAT : 0);
    Fd fd{::openat(parent->dir.get(), parent->name.c_str(), flags, 0644)};
    if (!fd) return std::unexpected(system_error(errno, std::string{path}));
    struct stat st {};
    if (::fstat(fd.get(), &st) != 0) return std::unexpected(system_error(errno, std::string{path}));
    if (!S_ISREG(st.st_mode)) return std::unexpected(refuse(std::string{path} + " is not a file"));
    return fd;
}

std::expected<std::optional<std::uint64_t>, PathError> Sandbox::size(std::string_view path) const {
    auto parent = walk(path);
    if (!parent) {
        if (parent.error().error == ENOENT) return std::optional<std::uint64_t>{};
        return std::unexpected(parent.error());
    }
    struct stat st {};
    if (::fstatat(parent->dir.get(), parent->name.c_str(), &st, AT_SYMLINK_NOFOLLOW) != 0) {
        if (errno == ENOENT) return std::optional<std::uint64_t>{};
        return std::unexpected(system_error(errno, std::string{path}));
    }
    if (!S_ISREG(st.st_mode)) return std::unexpected(refuse(std::string{path} + " is not a file"));
    return std::optional<std::uint64_t>{static_cast<std::uint64_t>(st.st_size)};
}

}  // namespace ufork::devices
