#include "ufork/devices/clock.hpp"

#include "ufork/core/machine.hpp"
#include "ufork/fixnum.hpp"

namespace ufork::devices {

Status ClockDevice::handle_event(DeviceContext& ctx, const EventRef& event) {
    const Word customer = event.message;
    if (!customer.is_cap()) return std::unexpected(E_NOT_CAP);
    const Num now = fixnum::wrap(ctx.machine().clock().now_us());
    return ctx.send(event.sponsor, customer, fix(now));
}

}  // namespace ufork::devices
