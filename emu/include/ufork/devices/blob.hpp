// The blob device, key 4 (uFork blob_dev.md, rs blob_dev.rs): byte arrays
// held on the host, handed to programs as proxies whose handle names the
// array, and freed when the collector drops the proxy. Like the JavaScript
// device, blobs live on the host heap; the total is capped, and an
// allocation beyond the cap produces #?.
#pragma once

#include <cstdint>
#include <unordered_map>
#include <vector>

#include "ufork/core/device.hpp"

namespace ufork::devices {

class BlobDevice final : public Device {
public:
    explicit BlobDevice(std::size_t max_bytes = std::size_t{1} << 26) : max_{max_bytes} {}

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;
    void drop_proxy(DeviceContext& ctx, Word proxy) override;

    [[nodiscard]] std::size_t live() const noexcept { return blobs_.size(); }
    [[nodiscard]] std::size_t bytes() const noexcept { return bytes_; }

private:
    Status allocate(DeviceContext& ctx, const EventRef& e);
    Status request(DeviceContext& ctx, const EventRef& e, std::vector<std::uint8_t>& blob);

    std::unordered_map<Num, std::vector<std::uint8_t>> blobs_;
    Num next_ = 0;
    std::size_t bytes_ = 0;
    std::size_t max_;
};

}  // namespace ufork::devices
