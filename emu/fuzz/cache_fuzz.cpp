// libFuzzer target: a file of native code with changed headers and tables and
// a checksum that fits. Native code itself is not changed and never executed:
// nothing can make wrong code safe, which is why only the user may write it.
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <optional>
#include <vector>

#include "support/jit_machines.hpp"
#include "ufork/jit/cache.hpp"

namespace {

using namespace ufork;
namespace fs = std::filesystem;

// Takes any code over, and retreats instead of running it.
class NoCompiler final : public NativeCompiler {
public:
    NativeUnit compile(std::span<const Quad>, std::span<const DecodedInstr>, Raw, Raw, Raw,
                       std::vector<std::uint8_t>&) override {
        return {};
    }
    void run(NativeState& s, const void*) noexcept override { s.retreated = 1; }
    void clear() noexcept override {}
    std::span<const std::uint32_t> code() const noexcept override { return code_; }
    const void* take_over(std::span<const std::uint32_t> code) noexcept override {
        code_.assign(code.begin(), code.end());
        return code_.data();
    }
    std::int64_t units() const noexcept override { return 0; }
    std::int64_t code_bytes() const noexcept override { return 0; }

private:
    std::vector<std::uint32_t> code_;
};

struct Setup {
    fs::path dir;
    fs::path file;
    std::vector<std::byte> good;
    Setup() {
        std::string name = (fs::temp_directory_path() / "furca-cache-fuzz-XXXXXX").string();
        if (::mkdtemp(name.data()) == nullptr) std::abort();
        dir = name;
        const auto m = test::machine(test::small());
        run(*m);
        if (m->native_cache()->report().bytes_written == 0) std::abort();
        file = fs::directory_iterator {
            dir
        } -> path();
        std::ifstream f(file, std::ios::binary);
        good.resize(fs::file_size(file));
        f.read(reinterpret_cast<char*>(good.data()), static_cast<std::streamsize>(good.size()));
    }
    Setup(const Setup&) = delete;
    Setup& operator=(const Setup&) = delete;
    ~Setup() { fs::remove_all(dir); }

    void run(Machine& m) const {
        m.set_native_cache(jit::make_cache(
            {.dir = dir, .reachable = {}, .code_limit = test::small().jit_code_limit}));
        test::start(m, test::loop(20));
        if (m.run_loop(0) != fix(E_OK) || m.instructions() != 2 + 20 * 14 + 3) std::abort();
        m.save_native_code();
    }
};

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    static const Setup setup;
    std::vector<std::byte> bad = setup.good;
    jit::CacheHeader h;
    std::memcpy(&h, bad.data(), sizeof h);
    const std::size_t code = sizeof h + h.rom * sizeof(Quad) + h.ranges * 16 + h.entries * 16;
    const std::size_t costs = code + (h.code * 4 + 7) / 8 * 8;
    // Each change: a position in two bytes and a value in one or eight.
    test::Input in{std::span{data, size}};
    while (!in.empty()) {
        std::size_t at = in.byte();
        at = (at | static_cast<std::size_t>(in.byte()) << 8) % bad.size();
        if (at >= code && at < costs) continue;
        const std::size_t width = in.below(2) == 0 ? 1 : 8;
        for (std::size_t i = 0; i < width && at + i < bad.size(); ++i)
            if (at + i < code || at + i >= costs) bad[at + i] = std::byte{in.byte()};
    }
    std::memcpy(&h, bad.data(), sizeof h);
    h.checksum = 0;
    const auto seed = jit::checksum(std::as_bytes(std::span{&h, 1}), 0);
    h.checksum = jit::checksum(std::span{bad}.subspan(sizeof h), seed);
    std::memcpy(bad.data(), &h, sizeof h);
    // The file is overwritten in place, so it keeps its mode.
    std::ofstream{setup.file, std::ios::binary | std::ios::trunc}.write(
        reinterpret_cast<const char*>(bad.data()), static_cast<std::streamsize>(bad.size()));
    Config c = test::small();
    c.jit = Jit::on;
    Machine m{c};
    m.set_native_compiler(std::make_unique<NoCompiler>());
    setup.run(m);
    return 0;
}
