#include "ufork/devices/fs.hpp"

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <string>

#include "ufork/core/machine.hpp"

namespace ufork::devices {

namespace {

// requestor.md: the callback gets `#t,output` or `#f,error`.
Status reply(HostContext& ctx, const EventRef& e, Word callback, bool ok, Word value) {
    const auto r = ctx.machine().reserve(Quad{PAIR_T, ok ? TRUE : FALSE, value, UNDEF});
    if (!r) return std::unexpected(E_NO_MEM);
    return ctx.device().send(e.sponsor, callback, *r);
}

Status fail(HostContext& ctx, const EventRef& e, Word callback) {
    return reply(ctx, e, callback, false, fix(E_FAIL));
}

}  // namespace

Status FsDevice::handle_event(HostContext& ctx, Num object, const EventRef& e) {
    const Word callback = ctx.device().nth(e.message, 2);  // to_cancel,callback,input
    if (!callback.is_cap()) return std::unexpected(E_NOT_CAP);
    const Word input = ctx.device().nth(e.message, -2);
    if (object == 0) return device_request(ctx, e, callback, input);
    const auto it = files_.find(object);
    if (it == files_.end()) return fail(ctx, e, callback);
    return file_request(ctx, it->second, e, callback, input);
}

// fs_file,path,create gives a file; fs_meta,path a dictionary or #?.
Status FsDevice::device_request(HostContext& ctx, const EventRef& e, Word callback, Word input) {
    DeviceContext& d = ctx.device();
    const Word kind = d.nth(input, 1);
    const bool is_file = kind == fix(FS_FILE);
    if (!is_file && kind != fix(FS_META)) return std::unexpected(E_BOUNDS);
    const Word path_blob = is_file ? d.nth(input, 2) : d.nth(input, -1);
    const auto* path_bytes = blobs_.find(ctx.machine(), path_blob);
    if (path_bytes == nullptr) return std::unexpected(E_NOT_CAP);
    const std::string path(path_bytes->begin(), path_bytes->end());
    if (!is_file) {
        const auto size = sandbox_.size(path);
        if (!size) return fail(ctx, e, callback);
        const auto& bytes = *size;
        if (!bytes) return reply(ctx, e, callback, true, UNDEF);
        const auto dict =
            ctx.machine().reserve(Quad{DICT_T, fix(FS_SIZE), fix(static_cast<Num>(*bytes)), NIL});
        if (!dict) return std::unexpected(E_NO_MEM);
        return reply(ctx, e, callback, true, *dict);
    }
    const Word create = d.nth(input, -2);
    if (create != TRUE && create != FALSE) return std::unexpected(E_BOUNDS);
    auto fd = sandbox_.open_file(path, create == TRUE);
    if (!fd) return fail(ctx, e, callback);
    const Num id = next_++;
    const auto proxy = ctx.make_proxy(id);
    if (!proxy) return std::unexpected(proxy.error());
    files_.emplace(id, std::move(*fd));
    return reply(ctx, e, callback, true, *proxy);
}

// A size reads, a blob writes, #nil truncates, origin,offset seeks.
Status FsDevice::file_request(HostContext& ctx, Fd& fd, const EventRef& e, Word callback,
                              Word input) {
    Machine& m = ctx.machine();
    if (input.is_fix()) {
        const Num size = input.fix();
        if (size < 0) return std::unexpected(E_BOUNDS);
        // The buffer holds no more than the file has left, and no more than
        // the blob device may still hold: a program cannot make the host
        // allocate what it asks for.
        struct stat st {};
        const off_t at = ::lseek(fd.get(), 0, SEEK_CUR);
        if (at < 0 || ::fstat(fd.get(), &st) != 0) return fail(ctx, e, callback);
        const auto left = static_cast<std::uint64_t>(std::max<off_t>(st.st_size - at, 0));
        const std::uint64_t want = std::min(static_cast<std::uint64_t>(size), left);
        if (want > blobs_.remaining()) return fail(ctx, e, callback);
        std::vector<std::uint8_t> buf(static_cast<std::size_t>(want));
        const ssize_t n = want == 0 ? 0 : ::read(fd.get(), buf.data(), buf.size());
        if (n < 0) return fail(ctx, e, callback);
        if (n == 0 && size > 0) return reply(ctx, e, callback, true, NIL);  // the end
        buf.resize(static_cast<std::size_t>(n));
        const auto blob = blobs_.make(ctx.device(), std::move(buf));
        if (!blob) return fail(ctx, e, callback);
        return reply(ctx, e, callback, true, *blob);
    }
    if (input.is_cap()) {
        const auto* bytes = blobs_.find(m, input);
        if (bytes == nullptr) return std::unexpected(E_NOT_CAP);
        std::size_t done = 0;
        while (done < bytes->size()) {
            const ssize_t n = ::write(fd.get(), bytes->data() + done, bytes->size() - done);
            if (n <= 0) return fail(ctx, e, callback);
            done += static_cast<std::size_t>(n);
        }
        return reply(ctx, e, callback, true, UNDEF);
    }
    if (input == NIL) {
        const off_t at = ::lseek(fd.get(), 0, SEEK_CUR);
        if (at < 0 || ::ftruncate(fd.get(), at) != 0) return fail(ctx, e, callback);
        return reply(ctx, e, callback, true, UNDEF);
    }
    const Word origin = ctx.device().nth(input, 1);
    const Word offset = ctx.device().nth(input, -1);
    if (origin != fix(FS_BEGIN)) return std::unexpected(E_BOUNDS);  // as fs_dev.js
    if (!offset.is_fix()) return std::unexpected(E_NOT_FIX);
    struct stat st {};
    if (::fstat(fd.get(), &st) != 0) return fail(ctx, e, callback);
    const Num to = offset.fix();
    const bool inside = to >= 0 && to <= static_cast<Num>(st.st_size);
    const Num clamped = to < 0 ? 0 : (inside ? to : static_cast<Num>(st.st_size));
    if (::lseek(fd.get(), static_cast<off_t>(clamped), SEEK_SET) < 0) return fail(ctx, e, callback);
    return reply(ctx, e, callback, true, inside ? TRUE : FALSE);
}

void FsDevice::drop_object(HostContext&, Num object) {
    files_.erase(object);  // closes the file
}

}  // namespace ufork::devices
