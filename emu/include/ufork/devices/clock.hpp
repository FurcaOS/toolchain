// The clock device, key 1 (uFork clock_dev.md): a request is a customer, to
// which the device sends the microseconds of the host clock as a fixnum,
// wrapping around on overflow.
#pragma once

#include "ufork/core/device.hpp"

namespace ufork::devices {

class ClockDevice final : public Device {
public:
    ClockDevice() = default;

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;
};

}  // namespace ufork::devices
