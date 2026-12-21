// libFuzzer target: loads arbitrary bytes as a static image and as a dynamic
// program, and runs what loads under small quotas. A load must fail with a
// LoadError or leave a machine that runs; nothing may crash.
#include <unistd.h>

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <span>
#include <sstream>
#include <string>

#include "support/protocol_lib.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

std::filesystem::path lib_dir;

Config small() {
    Config c;
    c.rom_max = std::uint64_t{1} << 16;
    c.ram_init = 256;
    c.ram_max = std::uint64_t{1} << 14;
    c.quota_memory = 4096;
    c.quota_events = 256;
    c.quota_cycles = 1 << 14;
    c.refill = Refill::never;
    c.gc_free_divisor = 2;
    return c;
}

void run(Machine& m) {
    (void)m.run_loop(1 << 14);
    m.gc_collect();
}

}  // namespace

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    // A library that inputs may name in DT_NEEDED.
    lib_dir =
        std::filesystem::temp_directory_path() / ("furca-load-fuzz-" + std::to_string(::getpid()));
    std::filesystem::create_directories(lib_dir);
    test::put(lib_dir / "examples.cell.so", elf::write_shared_object(test::protocol_library()));
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    const std::span<const std::byte> bytes{reinterpret_cast<const std::byte*>(data), size};
    std::ostringstream out;
    {
        Machine m{small()};
        m.install_device(0, std::make_unique<devices::DebugDevice>(out));
        Loader l{m};
        if (l.load_image(bytes, "fuzz")) run(m);
    }
    {
        Machine m{small()};
        m.install_device(0, std::make_unique<devices::DebugDevice>(out));
        Loader l{m, LoadOptions{.lib_path = {lib_dir}}};
        if (l.load_program(bytes, "fuzz")) {
            run(m);
            // Loading again after the collection exercises unloading.
            if (l.load_program(bytes, "fuzz")) run(m);
        }
    }
    return 0;
}
