// The debug device, key 0: prints each message as one line (design §9.2).
#pragma once

#include <iostream>

#include "ufork/core/device.hpp"

namespace ufork::devices {

class DebugDevice final : public Device {
public:
    explicit DebugDevice(std::ostream& out = std::cerr) : out_{out} {}

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;

private:
    std::ostream& out_;
};

}  // namespace ufork::devices
