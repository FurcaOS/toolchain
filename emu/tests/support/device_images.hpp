// Static images that use the core devices through the boot message, for
// the end-to-end tests.
#pragma once

#include "support/echo.hpp"
#include "support/quad_builder.hpp"
#include "ufork/elf/writer.hpp"

namespace test {

[[nodiscard]] inline std::vector<std::byte> image_of(const QuadBuilder& b,
                                                     std::vector<std::int32_t> devices) {
    using namespace ufork;
    elf::ImageSpec spec;
    const auto r = reserved_rom();
    spec.rom.assign(r.begin(), r.end());
    const auto code = b.build();
    spec.rom.insert(spec.rom.end(), code.begin(), code.end());
    spec.devices = std::move(devices);
    return elf::write_image(spec);
}

// Pushes the capability of device `key` from the boot message.
inline QuadBuilder& grant(QuadBuilder& b, std::int64_t key) {
    using namespace ufork;
    return b.op(Op::msg, fix(0)).push(fix(key)).op(Op::dict, DictOp::get);
}

// Echoes standard input to standard output.
[[nodiscard]] inline std::vector<std::byte> echo_image() {
    using namespace ufork;
    QuadBuilder b;
    b.push(UNDEF);
    grant(b, 3).push("echo").op(Op::actor, ActorOp::create);
    b.op(Op::actor, ActorOp::send).end_commit();
    echo_behavior(b);
    return image_of(b, {3});
}

// After 50 ms, the timer sends the debug device to the clock, which sends
// it the time.
[[nodiscard]] inline std::vector<std::byte> timer_image() {
    using namespace ufork;
    QuadBuilder b;
    grant(b, 0);
    grant(b, 1).op(Op::pair, fix(1));      // clock,debug
    b.push(fix(50)).op(Op::pair, fix(1));  // 50,clock,debug
    grant(b, 2).op(Op::actor, ActorOp::send).end_commit();
    return image_of(b, {0, 1, 2});
}

// Asks the random device for ten fixnums for the debug device.
[[nodiscard]] inline std::vector<std::byte> random_image() {
    using namespace ufork;
    QuadBuilder b;
    grant(b, 0);
    grant(b, 5);
    for (int i = 0; i < 10; ++i) {
        b.op(Op::pick, fix(2)).op(Op::pick, fix(2)).op(Op::actor, ActorOp::send);
    }
    b.end_commit();
    return image_of(b, {0, 5});
}

}  // namespace test
