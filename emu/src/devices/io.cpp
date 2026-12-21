#include "ufork/devices/io.hpp"

#include <sys/select.h>
#include <unistd.h>

#include <array>
#include <cerrno>
#include <ostream>

#include "ufork/core/machine.hpp"

namespace ufork::devices {

namespace {

constexpr Num REPLACEMENT = 0xFFFD;

// Decodes the complete UTF-8 sequences at the front of `bytes` and removes
// them; at the end of the input, an incomplete sequence is decoded too.
void decode_utf8(std::string& bytes, std::deque<Num>& out, bool end) {
    std::size_t i = 0;
    while (i < bytes.size()) {
        const auto b0 = static_cast<unsigned char>(bytes[i]);
        const std::size_t len = b0 < 0x80           ? 1
                                : (b0 >> 5) == 0x6  ? 2
                                : (b0 >> 4) == 0xE  ? 3
                                : (b0 >> 3) == 0x1E ? 4
                                                    : 0;
        if (len == 0) {  // a stray continuation byte or an invalid lead byte
            out.push_back(REPLACEMENT);
            ++i;
            continue;
        }
        if (i + len > bytes.size()) {
            if (!end) break;  // wait for the rest of the sequence
            out.push_back(REPLACEMENT);
            i = bytes.size();
            break;
        }
        Num cp = len == 1 ? b0 : b0 & (0x7F >> len);
        bool ok = true;
        for (std::size_t k = 1; k < len; ++k) {
            const auto b = static_cast<unsigned char>(bytes[i + k]);
            if ((b & 0xC0) != 0x80) {
                ok = false;
                break;
            }
            cp = (cp << 6) | (b & 0x3F);
        }
        if (!ok) {
            out.push_back(REPLACEMENT);
            ++i;
            continue;
        }
        out.push_back(cp);
        i += len;
    }
    bytes.erase(0, i);
}

void encode_utf8(std::ostream& out, Num code) {
    const auto cp = static_cast<std::uint32_t>(code & 0x1FFFFF);
    if (cp < 0x80) {
        out.put(static_cast<char>(cp));
    } else if (cp < 0x800) {
        out.put(static_cast<char>(0xC0 | (cp >> 6)));
        out.put(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        out.put(static_cast<char>(0xE0 | (cp >> 12)));
        out.put(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.put(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
        out.put(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
        out.put(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out.put(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.put(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

}  // namespace

Input::Read FdInput::read_available(std::string& out) {
    std::array<char, 4096> buf{};
    Read result = Read::none;
    // select(2), not poll(2): on macOS, poll does not work on devices such
    // as terminals and /dev/null.
    for (;;) {
        fd_set ready;
        FD_ZERO(&ready);
        FD_SET(fd_, &ready);
        timeval now{0, 0};
        const int n = ::select(fd_ + 1, &ready, nullptr, nullptr, &now);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) return Read::end;  // not a readable descriptor
        if (n == 0) return result;
        const ssize_t got = ::read(fd_, buf.data(), buf.size());
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return Read::end;
        out.append(buf.data(), static_cast<std::size_t>(got));
        result = Read::data;
    }
}

Input::Read BufferInput::read_available(std::string& out) {
    if (given_) return Read::end;
    given_ = true;
    out += bytes_;
    return bytes_.empty() ? Read::end : Read::data;
}

std::string read_all(int fd) {
    std::string all;
    std::array<char, 4096> buf{};
    for (;;) {
        const ssize_t got = ::read(fd, buf.data(), buf.size());
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return all;
        all.append(buf.data(), static_cast<std::size_t>(got));
    }
}

IoDevice::IoDevice(std::unique_ptr<Input> in, std::ostream& out) : in_{std::move(in)}, out_{out} {}

void IoDevice::fill(DeviceContext& ctx) {
    if (!end_ && chars_.empty()) {
        if (in_->read_available(bytes_) == Input::Read::end) end_ = true;
        decode_utf8(bytes_, chars_, end_);
    }
    next_poll_ = ctx.machine().clock().now_us() + POLL_US;
}

Status IoDevice::answer(DeviceContext& ctx, Word event, Word value) {
    Machine& m = ctx.machine();
    const auto result = m.reserve(Quad{PAIR_T, TRUE, value, UNDEF});  // #t,value
    if (!result) return std::unexpected(E_NO_MEM);
    m.set_y(event, *result);
    m.event_enqueue(event);
    return {};
}

Status IoDevice::handle_event(DeviceContext& ctx, const EventRef& e) {
    Machine& m = ctx.machine();
    if (!m.typeq(PAIR_T, e.message)) return {};  // ignored, as io_dev.rs does
    const Word callback = ctx.nth(e.message, 2);
    if (!callback.is_cap()) return std::unexpected(E_NOT_CAP);
    const Word input = ctx.nth(e.message, -2);
    if (input.is_fix()) {  // write
        encode_utf8(out_, input.fix());
        out_.flush();
        const auto ev = m.reserve(Quad{e.sponsor, callback, UNDEF, NIL});
        if (!ev) return std::unexpected(E_NO_MEM);
        return answer(ctx, *ev, UNDEF);
    }
    if (input != UNDEF) return {};                          // ignored
    if (waiting_ != UNDEF) return std::unexpected(E_FAIL);  // a read is in progress
    const auto ev = m.reserve(Quad{e.sponsor, callback, UNDEF, NIL});
    if (!ev) return std::unexpected(E_NO_MEM);
    fill(ctx);
    if (!chars_.empty()) {
        const Num c = chars_.front();
        chars_.pop_front();
        return answer(ctx, *ev, fix(c));
    }
    if (!end_) waiting_ = *ev;  // else never answered
    return {};
}

std::optional<Wakeup> IoDevice::pending() const {
    if (waiting_ == UNDEF || end_) return std::nullopt;
    return Wakeup{next_poll_};
}

void IoDevice::poll(DeviceContext& ctx) {
    fill(ctx);
    if (waiting_ == UNDEF) return;
    if (!chars_.empty()) {
        const Num c = chars_.front();
        chars_.pop_front();
        const Word ev = waiting_;
        waiting_ = UNDEF;
        (void)answer(ctx, ev, fix(c));
    } else if (end_) {
        waiting_ = UNDEF;  // the input ended: the read is never answered
    }
}

void IoDevice::roots(std::vector<Word>& out) const {
    if (waiting_ != UNDEF) out.push_back(waiting_);
}

}  // namespace ufork::devices
