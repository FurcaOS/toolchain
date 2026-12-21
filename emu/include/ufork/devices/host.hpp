// The host device, key 11 (uFork host_dev.md): it serves dynamic devices,
// such as the file-system device with the key 103. A program reaches a
// dynamic device, and the objects it makes (such as open files), through
// proxies of the host device; each proxy has a handle of its own that names
// the dynamic device and the object.
#pragma once

#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <vector>

#include "ufork/core/device.hpp"

namespace ufork::devices {

class HostDevice;

// What a dynamic device may do while it handles a request.
class HostContext {
public:
    HostContext(DeviceContext& ctx, HostDevice& host, std::int64_t key) noexcept
        : ctx_{ctx}, host_{host}, key_{key} {}

    [[nodiscard]] DeviceContext& device() noexcept { return ctx_; }
    [[nodiscard]] Machine& machine() noexcept { return ctx_.machine(); }
    // A new proxy for `object` of this dynamic device.
    [[nodiscard]] std::expected<Word, Error> make_proxy(Num object) noexcept;

private:
    DeviceContext& ctx_;
    HostDevice& host_;
    std::int64_t key_;
};

class DynamicDevice {
public:
    virtual ~DynamicDevice() = default;
    DynamicDevice(const DynamicDevice&) = delete;
    DynamicDevice& operator=(const DynamicDevice&) = delete;
    DynamicDevice(DynamicDevice&&) = delete;
    DynamicDevice& operator=(DynamicDevice&&) = delete;

    // An event to a proxy of `object`; object 0 is the device itself.
    [[nodiscard]] virtual Status handle_event(HostContext& ctx, Num object,
                                              const EventRef& event) = 0;
    // The last proxy of `object` was collected.
    virtual void drop_object(HostContext& /*ctx*/, Num /*object*/) {}
    [[nodiscard]] virtual std::optional<Wakeup> pending() const { return std::nullopt; }
    virtual void poll(HostContext& /*ctx*/) {}
    virtual void roots(std::vector<Word>& /*out*/) const {}

protected:
    DynamicDevice() = default;
};

class HostDevice final : public Device {
public:
    void serve(std::int64_t key, std::unique_ptr<DynamicDevice> device);
    [[nodiscard]] bool serves(std::int64_t key) const noexcept { return served_.contains(key); }
    [[nodiscard]] DynamicDevice* dynamic(std::int64_t key) const noexcept;
    // A proxy of the dynamic device `key` itself, for a boot message.
    [[nodiscard]] std::expected<Word, Error> device_proxy(DeviceContext& ctx, std::int64_t key);
    // A proxy of `object` of the dynamic device `key`.
    [[nodiscard]] std::expected<Word, Error> make_proxy(DeviceContext& ctx, std::int64_t key,
                                                        Num object) noexcept;
    [[nodiscard]] std::size_t live_proxies() const noexcept { return handles_.size(); }

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;
    void drop_proxy(DeviceContext& ctx, Word proxy) override;
    [[nodiscard]] std::optional<Wakeup> pending() const override;
    void poll(DeviceContext& ctx) override;
    void roots(std::vector<Word>& out) const override;
    [[nodiscard]] std::vector<std::int64_t> served() const override;
    [[nodiscard]] std::expected<Word, Error> grant(DeviceContext& ctx, std::int64_t key) override;

private:
    struct Endpoint {
        std::int64_t key = 0;
        Num object = 0;
    };
    std::map<std::int64_t, std::unique_ptr<DynamicDevice>> served_;
    std::map<Num, Endpoint> handles_;
    Num next_ = 0;
};

}  // namespace ufork::devices
