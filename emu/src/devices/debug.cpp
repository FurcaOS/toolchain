#include "ufork/devices/debug.hpp"

#include "ufork/core/machine.hpp"
#include "ufork/core/printer.hpp"

namespace ufork::devices {

Status DebugDevice::handle_event(DeviceContext& ctx, const EventRef& event) {
    out_ << format_value(ctx.machine(), event.message) << '\n';
    out_.flush();
    return {};
}

}  // namespace ufork::devices
