// The files that keep native code between runs (emulator design §7.6, *Cache*).
#include "ufork/jit/cache.hpp"

#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/acl.h>
#endif

#include <algorithm>
#include <array>
#include <bit>
#include <cerrno>
#include <cstring>
#include <ctime>
#include <optional>
#include <string_view>
#include <system_error>
#include <type_traits>
#include <utility>

#include "ufork/core/machine.hpp"

namespace ufork::jit {

namespace {

constexpr std::size_t KEEP = 16;     // files, after writing one
constexpr std::size_t GROWTH = 16;   // write again if the code grew by 1/GROWTH
constexpr std::time_t STALE = 3600;  // seconds until a temporary file is left over
// The file-system device refuses such names (Sandbox::open_file).
constexpr std::string_view PREFIX = "furca-";
constexpr std::string_view SUFFIX = ".jit";
constexpr std::string_view TEMPORARY = ".tmp";
constexpr std::size_t DIGITS = 16;

// --- Files ----------------------------------------------------------------------

class Fd {
public:
    explicit Fd(int fd = -1) noexcept : fd_{fd} {}
    Fd(Fd&& o) noexcept : fd_{std::exchange(o.fd_, -1)} {}
    Fd& operator=(Fd&& o) noexcept {
        std::swap(fd_, o.fd_);
        return *this;
    }
    Fd(const Fd&) = delete;
    Fd& operator=(const Fd&) = delete;
    ~Fd() {
        if (fd_ >= 0) ::close(fd_);
    }
    [[nodiscard]] int get() const noexcept { return fd_; }
    [[nodiscard]] explicit operator bool() const noexcept { return fd_ >= 0; }
    // Closes the file; false if that reports a failed write.
    [[nodiscard]] bool close() noexcept { return ::close(std::exchange(fd_, -1)) == 0; }

private:
    int fd_;
};

std::string reason(int error) {
    return std::generic_category().message(error);
}

bool read_all(int fd, std::byte* to, std::size_t bytes) noexcept {
    while (bytes > 0) {
        const ssize_t n = ::read(fd, to, bytes);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        to += n;
        bytes -= static_cast<std::size_t>(n);
    }
    return true;
}

bool write_all(int fd, const std::byte* from, std::size_t bytes) noexcept {
    while (bytes > 0) {
        const ssize_t n = ::write(fd, from, bytes);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        from += n;
        bytes -= static_cast<std::size_t>(n);
    }
    return true;
}

bool same_file(const struct stat& a, const struct stat& b) noexcept {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

// --- Trust ------------------------------------------------------------------------

#ifdef __APPLE__
// Whether an access control list allows anybody anything, which the mode does
// not show; true if that cannot be found out. What it denies does no harm.
bool opened_by_acl(int fd) {
    const std::unique_ptr<std::remove_pointer_t<acl_t>, int (*)(void*)> acl{
        ::acl_get_fd_np(fd, ACL_TYPE_EXTENDED), ::acl_free};
    if (!acl) return errno != ENOENT && errno != ENOTSUP && errno != EOPNOTSUPP;
    acl_entry_t entry = nullptr;
    for (int which = ACL_FIRST_ENTRY; ::acl_get_entry(acl.get(), which, &entry) == 0;
         which = ACL_NEXT_ENTRY) {
        acl_tag_t tag = ACL_UNDEFINED_TAG;
        if (::acl_get_tag_type(entry, &tag) != 0 || tag != ACL_EXTENDED_DENY) return true;
    }
    return false;
}
#else
// On Linux the group bits of the mode hold the most that a list allows.
bool opened_by_acl(int /*fd*/) {
    return false;
}
#endif

// Why the open file or directory `what` could have been written by somebody else.
std::optional<std::string> foreign(int fd, const struct stat& st, const std::string& what) {
    if (st.st_uid != ::geteuid()) return what + " belongs to another user";
    if ((st.st_mode & (S_IWGRP | S_IWOTH)) != 0) return "others can write to " + what;
    if (opened_by_acl(fd)) return "an access control list opens " + what + " to others";
    return std::nullopt;
}

// To walk up, a directory need not be readable.
#ifdef O_PATH
constexpr int WALK = O_PATH | O_DIRECTORY | O_CLOEXEC;
#elif defined(O_SEARCH)
constexpr int WALK = O_SEARCH | O_DIRECTORY | O_CLOEXEC;
#else
constexpr int WALK = O_RDONLY | O_DIRECTORY | O_CLOEXEC;
#endif

// Whether the directory `inner` is `outer` or lies below it; true if that
// cannot be found out. It compares the directories themselves on the way up,
// so it does not matter through which links or spellings they were named.
bool lies_within(int inner, int outer) noexcept {
    struct stat top {};
    struct stat here {};
    if (::fstat(outer, &top) != 0 || ::fstat(inner, &here) != 0) return true;
    Fd at;
    int fd = inner;
    while (true) {
        if (same_file(here, top)) return true;
        Fd parent{::openat(fd, "..", WALK)};
        struct stat above {};
        if (!parent || ::fstat(parent.get(), &above) != 0) return true;
        if (same_file(above, here)) return false;  // the root
        here = above;
        at = std::move(parent);
        fd = at.get();
    }
}

// --- Format ------------------------------------------------------------------------

struct FileRange {
    std::uint64_t base;
    std::uint64_t quads;
};

constexpr std::uint64_t padded(std::uint64_t bytes) noexcept {
    return (bytes + 7) / 8 * 8;
}

// Where the parts of a file with this header are, or nothing for sizes that
// are out of their limits.
struct Layout {
    std::uint64_t rom = sizeof(CacheHeader);
    std::uint64_t ranges = 0;
    std::uint64_t entries = 0;
    std::uint64_t code = 0;
    std::uint64_t costs = 0;
    std::uint64_t end = 0;
};
std::optional<Layout> layout(const CacheHeader& h) noexcept {
    constexpr std::uint64_t MOST_QUADS = std::uint64_t{1} << 32;  // NativeEntry::quad
    if (h.rom > MOST_QUADS || h.ranges > h.rom || h.entries > h.rom) return std::nullopt;
    if (h.code_limit > std::uint64_t{1} << 40) return std::nullopt;
    if (h.code > h.code_limit / sizeof(std::uint32_t) || h.costs > h.code_limit) {
        return std::nullopt;
    }
    Layout l;
    l.ranges = l.rom + h.rom * sizeof(Quad);
    l.entries = l.ranges + h.ranges * sizeof(FileRange);
    l.code = l.entries + h.entries * sizeof(NativeEntry);
    l.costs = l.code + padded(h.code * sizeof(std::uint32_t));
    l.end = l.costs + padded(h.costs);
    return l;
}

std::vector<FileRange> file_ranges(std::span<const RomRange> ranges) {
    std::vector<FileRange> out;
    out.reserve(ranges.size());
    for (const RomRange& r : ranges)
        out.push_back({r.base, r.quads});
    return out;
}

// The checksum of a complete file.
std::uint64_t file_checksum(CacheHeader header, std::span<const std::byte> file) noexcept {
    header.checksum = 0;
    return checksum(file.subspan(sizeof(CacheHeader)),
                    checksum(std::as_bytes(std::span{&header, 1}), 0));
}

bool is_name(std::string_view name) noexcept {
    return name.size() == PREFIX.size() + DIGITS + SUFFIX.size() && name.starts_with(PREFIX) &&
           name.ends_with(SUFFIX) &&
           name.substr(PREFIX.size(), DIGITS).find_first_not_of("0123456789abcdef") ==
               std::string_view::npos;
}

// name.tmp-PID
bool is_temporary(std::string_view name) {
    const std::size_t length = PREFIX.size() + DIGITS + SUFFIX.size();
    if (name.size() <= length + TEMPORARY.size() + 1 || !is_name(name.substr(0, length))) {
        return false;
    }
    const std::string_view rest = name.substr(length);
    return rest.starts_with(TEMPORARY) && rest[TEMPORARY.size()] == '-' &&
           rest.find_first_not_of("0123456789", TEMPORARY.size() + 1) == std::string_view::npos;
}

// --- The cache -----------------------------------------------------------------------

class FileCache final : public NativeCache {
public:
    explicit FileCache(const CacheOptions& o) : limit_{o.code_limit} { open(o); }

    void load(std::span<const Quad> rom, std::span<const RomRange> ranges,
              const std::function<bool(const NativeSnapshot&)>& take) override {
        if (off_) return;
        const Fd file{::openat(dir_.get(), name(rom, ranges).c_str(),
                               O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)};
        if (!file) {
            if (errno == ELOOP) refuse("the file is a symbolic link");
            return;
        }
        struct stat st {};
        if (::fstat(file.get(), &st) != 0) return refuse(reason(errno));
        if (!S_ISREG(st.st_mode) || st.st_nlink != 1) {
            return refuse("the file is no regular file with one link");
        }
        if (auto why = foreign(file.get(), st, "the file")) return refuse(std::move(*why));

        // Everything is checked before `take` sees it; what is wrong with the
        // file does not matter, because this run can write a new one.
        CacheHeader h;
        const auto size = static_cast<std::uint64_t>(st.st_size);
        if (size < sizeof h || !read_all(file.get(), as_writable(h), sizeof h)) return;
        const std::vector<FileRange> own = file_ranges(ranges);
        if (h.magic != CacheHeader::MAGIC || h.format != CacheHeader::FORMAT) return;
        if (h.build != header_build_ || h.code_limit != limit_) return;
        if (h.rom != rom.size() || h.ranges != own.size()) return;
        const auto l = layout(h);
        if (!l || l->end != size) return;
        const auto bytes =
            std::make_unique_for_overwrite<std::byte[]>(size);  // NOLINT(*-avoid-c-arrays)
        const std::span<std::byte> all{bytes.get(), size};
        if (!read_all(file.get(), &all[sizeof h], size - sizeof h)) return;
        if (file_checksum(h, all) != h.checksum) return;
        if (std::memcmp(&all[l->rom], rom.data(), rom.size_bytes()) != 0) return;
        if (!own.empty() &&
            std::memcmp(&all[l->ranges], own.data(), own.size() * sizeof(FileRange)) != 0) {
            return;
        }
        std::vector<NativeEntry> entries(h.entries);
        if (!entries.empty()) {
            std::memcpy(entries.data(), &all[l->entries], h.entries * sizeof(NativeEntry));
        }
        const NativeSnapshot snapshot{
            // Aligned: the parts of the file are, and new[] aligns to 16 bytes.
            // NOLINTNEXTLINE(*-reinterpret-cast)
            .code = {reinterpret_cast<const std::uint32_t*>(bytes.get() + l->code), h.code},
            .entries = entries,
            // NOLINTNEXTLINE(*-reinterpret-cast)
            .costs = {reinterpret_cast<const std::uint8_t*>(bytes.get() + l->costs), h.costs},
        };
        if (!take(snapshot)) return;
        loaded_code_ = h.code;
        report_.units_loaded =
            std::ranges::count_if(entries, [](const NativeEntry& e) { return e.code != 0; });
        ::futimens(file.get(), nullptr);  // the most recently used
    }

    void save(std::span<const Quad> rom, std::span<const RomRange> ranges,
              const NativeSnapshot& s) override {
        if (off_) return;
        if (std::ranges::none_of(s.entries, [](const NativeEntry& e) { return e.code != 0; })) {
            return;
        }
        if (loaded_code_ > 0 && s.code.size() < loaded_code_ + loaded_code_ / GROWTH) return;
        // A cache that fills the memory for native code would soon have
        // everything dropped.
        if (s.code.size_bytes() > limit_ / 4 * 3) {
            report_.problem = "there is too much native code";
            return;
        }
        const std::vector<FileRange> own = file_ranges(ranges);
        CacheHeader h;
        h.build = header_build_;
        h.code_limit = limit_;
        h.rom = rom.size();
        h.ranges = own.size();
        h.entries = s.entries.size();
        h.code = s.code.size();
        h.costs = s.costs.size();
        const auto l = layout(h);
        if (!l) return;
        std::vector<std::byte> file(l->end);
        const auto put = [&file](std::uint64_t at, std::span<const std::byte> part) {
            std::ranges::copy(part, file.begin() + static_cast<std::ptrdiff_t>(at));
        };
        put(l->rom, std::as_bytes(rom));
        put(l->ranges, std::as_bytes(std::span{own}));
        put(l->entries, std::as_bytes(s.entries));
        put(l->code, std::as_bytes(s.code));
        put(l->costs, std::as_bytes(s.costs));
        h.checksum = file_checksum(h, file);
        put(0, std::as_bytes(std::span{&h, 1}));
        const std::string to = name(rom, ranges);
        if (!write_file(to, file)) {
            report_.problem = "cannot write: " + reason(errno);
            return;
        }
        report_.bytes_written = static_cast<std::int64_t>(file.size());
        delete_old(to);
    }

    [[nodiscard]] const Report& report() const noexcept override { return report_; }

private:
    static std::byte* as_writable(CacheHeader& h) noexcept {
        return std::as_writable_bytes(std::span{&h, 1}).data();
    }

    // Opens the directory if it can be trusted.
    void open(const CacheOptions& o) {
        if (o.build.empty() || o.build.size() > header_build_.size()) {
            return refuse("the emulator has no build id");
        }
        std::ranges::copy(o.build, header_build_.begin());
        dir_ = Fd{::open(o.dir.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC)};
        struct stat st {};
        if (!dir_ || ::fstat(dir_.get(), &st) != 0) return refuse(reason(errno));
        if (auto why = foreign(dir_.get(), st, "the directory")) return refuse(std::move(*why));
        for (const auto& path : o.reachable) {
            const Fd other{::open(path.c_str(), WALK)};
            if (!other || lies_within(dir_.get(), other.get()) ||
                lies_within(other.get(), dir_.get())) {
                return refuse("the program can use " + path.string() +
                              ", which is not apart from the directory");
            }
        }
    }

    void refuse(std::string why) {
        off_ = true;
        report_.problem = std::move(why);
    }

    // The hash only finds the file; what counts is the comparison in load().
    [[nodiscard]] std::string name(std::span<const Quad> rom,
                                   std::span<const RomRange> ranges) const {
        std::uint64_t h = checksum(header_build_, limit_);
        h = checksum(std::as_bytes(rom), h);
        const std::vector<FileRange> own = file_ranges(ranges);
        h = checksum(std::as_bytes(std::span{own}), h);
        std::string name{PREFIX};
        for (int shift = 60; shift >= 0; shift -= 4)
            name += "0123456789abcdef"[h >> shift & 0xFU];
        return name += SUFFIX;
    }

    // Writes a temporary file and renames it, so that nobody sees a part of it;
    // false with errno.
    [[nodiscard]] bool write_file(const std::string& to, std::span<const std::byte> bytes) {
        const std::string temporary =
            to + std::string{TEMPORARY} + "-" + std::to_string(::getpid());
        constexpr int FLAGS = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC;
        Fd file{::openat(dir_.get(), temporary.c_str(), FLAGS, S_IRUSR | S_IWUSR)};
        if (!file && errno == EEXIST) {
            // Of a killed run with the same process id.
            ::unlinkat(dir_.get(), temporary.c_str(), 0);
            file = Fd{::openat(dir_.get(), temporary.c_str(), FLAGS, S_IRUSR | S_IWUSR)};
        }
        if (!file) return false;
        const bool ok = write_all(file.get(), bytes.data(), bytes.size()) && file.close() &&
                        ::renameat(dir_.get(), temporary.c_str(), dir_.get(), to.c_str()) == 0;
        if (!ok) {
            const int error = errno;
            ::unlinkat(dir_.get(), temporary.c_str(), 0);
            errno = error;
        }
        return ok;
    }

    // Deletes the cache files used least recently, except `newest`, until KEEP
    // are left, and what killed runs left over. Other runs may do the same at
    // the same time, so a missing file is no error.
    void delete_old(const std::string& newest) {
        const int fd = ::openat(dir_.get(), ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        const std::unique_ptr<DIR, int (*)(DIR*)> dir{fd < 0 ? nullptr : ::fdopendir(fd),
                                                      ::closedir};
        if (!dir) {
            if (fd >= 0) ::close(fd);
            return;
        }
        struct Old {
            std::pair<std::time_t, long> used;
            std::string name;
        };
        std::vector<Old> files;
        // NOLINTNEXTLINE(concurrency-mt-unsafe)
        while (const dirent* e = ::readdir(dir.get())) {
            const std::string name{&e->d_name[0]};
            const bool temporary = is_temporary(name);
            if ((!is_name(name) && !temporary) || name == newest) continue;
            struct stat st {};
            if (::fstatat(dir_.get(), name.c_str(), &st, AT_SYMLINK_NOFOLLOW) != 0) continue;
#ifdef __APPLE__
            const timespec t = st.st_mtimespec;
#else
            const timespec t = st.st_mtim;
#endif
            if (!temporary) {
                files.push_back({{t.tv_sec, t.tv_nsec}, name});
            } else if (std::time(nullptr) - t.tv_sec > STALE) {
                ::unlinkat(dir_.get(), name.c_str(), 0);
            }
        }
        if (files.size() < KEEP) return;
        std::ranges::sort(files, {}, &Old::used);
        files.resize(files.size() - (KEEP - 1));
        for (const Old& f : files)
            ::unlinkat(dir_.get(), f.name.c_str(), 0);
    }

    std::array<std::byte, 32> header_build_{};
    std::size_t limit_;
    Fd dir_;
    bool off_ = false;
    std::size_t loaded_code_ = 0;  // instructions; 0 if nothing was loaded
    Report report_;
};

}  // namespace

// Four lanes, so that the multiplications overlap.
std::uint64_t checksum(std::span<const std::byte> bytes, std::uint64_t seed) noexcept {
    constexpr std::uint64_t K = 0x9E3779B97F4A7C15U;
    const auto step = [](std::uint64_t lane, std::uint64_t w) {
        return std::rotl(lane ^ w, 31) * K;
    };
    std::array<std::uint64_t, 4> lanes{seed + 1, seed + 2, seed + 3, seed + 4};
    const std::byte* at = bytes.data();
    std::size_t words = bytes.size() / 8;
    for (; words >= 4; words -= 4, at += 32) {
        std::array<std::uint64_t, 4> w;  // NOLINT(*-member-init)
        std::memcpy(w.data(), at, sizeof w);
        lanes[0] = step(lanes[0], w[0]);
        lanes[1] = step(lanes[1], w[1]);
        lanes[2] = step(lanes[2], w[2]);
        lanes[3] = step(lanes[3], w[3]);
    }
    for (std::size_t i = 0; i < words; ++i, at += 8) {
        std::uint64_t w = 0;
        std::memcpy(&w, at, sizeof w);
        lanes[i] = step(lanes[i], w);
    }
    std::uint64_t h = bytes.size();
    for (const std::uint64_t lane : lanes)
        h = step(h, lane);
    return h ^ h >> 32;
}

std::unique_ptr<NativeCache> make_cache(const CacheOptions& options) {
    return std::make_unique<FileCache>(options);
}

}  // namespace ufork::jit
