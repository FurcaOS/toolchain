#include "ufork/devices/blob.hpp"

#include <algorithm>

#include "ufork/core/machine.hpp"
#include "ufork/devices/keys.hpp"

namespace ufork::devices {

Status BlobDevice::allocate(DeviceContext& ctx, const EventRef& e) {
    const Word cust = ctx.nth(e.message, 1);  // customer,size
    if (!cust.is_cap()) return std::unexpected(E_NOT_CAP);
    const Word size = ctx.nth(e.message, -1);
    if (!size.is_fix()) return std::unexpected(E_NOT_FIX);
    const Num n = size.fix();
    if (n < 0 || static_cast<std::uint64_t>(n) > max_ - bytes_) {
        return ctx.send(e.sponsor, cust, UNDEF);  // cannot be satisfied
    }
    const Num id = next_++;
    const auto proxy = ctx.reserve_proxy(e.target, fix(id));
    if (!proxy) return std::unexpected(proxy.error());
    blobs_.emplace(id, std::vector<std::uint8_t>(static_cast<std::size_t>(n), 0));
    bytes_ += static_cast<std::size_t>(n);
    return ctx.send(e.sponsor, cust, *proxy);
}

Status BlobDevice::request(DeviceContext& ctx, const EventRef& e, std::vector<std::uint8_t>& blob) {
    Machine& m = ctx.machine();
    const Word msg = e.message;
    const auto size = static_cast<Num>(blob.size());
    if (msg.is_cap()) return ctx.send(e.sponsor, msg, fix(size));  // size
    const Word head = ctx.nth(msg, 1);
    if (!head.is_cap()) {  // source: offset,size,customer
        const Word len = ctx.nth(msg, 2);
        const Word cust = ctx.nth(msg, -2);
        if (!head.is_fix() || !len.is_fix()) return std::unexpected(E_NOT_FIX);
        if (head.fix() < 0 || len.fix() < 0) return std::unexpected(E_BOUNDS);
        // From the end on there are 0 bytes, as uFork's JavaScript device
        // answers and the streams of its lib/blob_io.asm expect.
        const Num take = std::min(len.fix(), std::max<Num>(0, size - head.fix()));
        const auto tail = m.reserve(Quad{PAIR_T, fix(take), e.target, UNDEF});
        if (!tail) return std::unexpected(E_NO_MEM);
        const auto reply = m.reserve(Quad{PAIR_T, head, *tail, UNDEF});  // base,length,blob
        if (!reply) return std::unexpected(E_NO_MEM);
        return ctx.send(e.sponsor, cust, *reply);
    }
    const Word cust = head;
    const Word req = ctx.nth(msg, -1);
    if (req.is_fix()) {  // read: customer,offset
        const Num i = req.fix();
        const Word v = i >= 0 && i < size ? fix(blob[static_cast<std::size_t>(i)]) : UNDEF;
        return ctx.send(e.sponsor, cust, v);
    }
    if (m.typeq(PAIR_T, req)) {  // write: customer,offset,value
        const Word ofs = ctx.nth(req, 1);
        const Word val = ctx.nth(req, -1);
        Word ok = UNDEF;  // bad parameters
        if (ofs.is_fix() && val.is_fix()) {
            ok = FALSE;
            if (ofs.fix() >= 0 && ofs.fix() < size) {
                blob[static_cast<std::size_t>(ofs.fix())] = static_cast<std::uint8_t>(val.fix());
                ok = TRUE;
            }
        }
        return ctx.send(e.sponsor, cust, ok);
    }
    return std::unexpected(E_BOUNDS);
}

Status BlobDevice::handle_event(DeviceContext& ctx, const EventRef& e) {
    const Quad self = ctx.machine().get(Machine::cap_to_ptr(e.target));
    if (self[T] != PROXY_T) return allocate(ctx, e);
    const auto it = self[Y].is_fix() ? blobs_.find(self[Y].fix()) : blobs_.end();
    if (it == blobs_.end()) return std::unexpected(E_BOUNDS);
    return request(ctx, e, it->second);
}

std::expected<Word, Error> BlobDevice::make(DeviceContext& ctx, std::vector<std::uint8_t> bytes) {
    if (bytes.size() > max_ - bytes_) return std::unexpected(E_NO_MEM);
    const Num id = next_++;
    const auto proxy = ctx.reserve_proxy(device_cap(BLOB_KEY), fix(id));
    if (!proxy) return proxy;
    bytes_ += bytes.size();
    blobs_.emplace(id, std::move(bytes));
    return proxy;
}

const std::vector<std::uint8_t>* BlobDevice::find(const Machine& m, Word proxy) const noexcept {
    if (!proxy.is_cap()) return nullptr;
    const Quad q = m.get(Machine::cap_to_ptr(proxy));
    if (q[T] != PROXY_T || q[X] != device_cap(BLOB_KEY) || !q[Y].is_fix()) return nullptr;
    const auto it = blobs_.find(q[Y].fix());
    return it == blobs_.end() ? nullptr : &it->second;
}

void BlobDevice::drop_proxy(DeviceContext& ctx, Word proxy) {
    const Word handle = ctx.machine().get(Machine::cap_to_ptr(proxy))[Y];
    if (!handle.is_fix()) return;
    if (const auto it = blobs_.find(handle.fix()); it != blobs_.end()) {
        bytes_ -= it->second.size();
        blobs_.erase(it);
    }
}

}  // namespace ufork::devices
