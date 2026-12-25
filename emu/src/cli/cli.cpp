#include "ufork/cli/cli.hpp"

#include <unistd.h>

#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <ostream>

#include "ufork/cli/info.hpp"
#include "ufork/cli/options.hpp"
#include "ufork/cli/report.hpp"
#include "ufork/core/disasm.hpp"
#include "ufork/devices/blob.hpp"
#include "ufork/devices/clock.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/devices/fs.hpp"
#include "ufork/devices/host.hpp"
#include "ufork/devices/io.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/devices/random.hpp"
#include "ufork/devices/timer.hpp"
#include "ufork/elf/byte_reader.hpp"
#include "ufork/jit/cache.hpp"
#include "ufork/jit/jit.hpp"
#include "ufork/loader/loader.hpp"

namespace ufork::cli {

namespace {

std::optional<std::vector<std::byte>> read_file(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) return std::nullopt;
    std::vector<char> chars((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (in.bad()) return std::nullopt;
    std::vector<std::byte> bytes(chars.size());
    std::memcpy(bytes.data(), chars.data(), chars.size());
    return bytes;
}

// Installs the core devices, and with --fs the host device serving the
// file-system device; an --fs directory that cannot be opened is an error.
std::expected<void, std::string> install_devices(Machine& m, const Options& o, std::ostream& out,
                                                 std::ostream& err) {
    m.install_device(devices::DEBUG_KEY, std::make_unique<devices::DebugDevice>(err));
    m.install_device(devices::CLOCK_KEY, std::make_unique<devices::ClockDevice>());
    m.install_device(devices::TIMER_KEY, std::make_unique<devices::TimerDevice>());
    // In deterministic mode, standard input is read completely before the run.
    std::unique_ptr<devices::Input> in;
    if (o.config.deterministic) {
        in = std::make_unique<devices::BufferInput>(devices::read_all(STDIN_FILENO));
    } else {
        in = std::make_unique<devices::FdInput>(STDIN_FILENO);
    }
    m.install_device(devices::IO_KEY, std::make_unique<devices::IoDevice>(std::move(in), out));
    auto blobs = std::make_unique<devices::BlobDevice>();
    devices::BlobDevice& blob_dev = *blobs;
    m.install_device(devices::BLOB_KEY, std::move(blobs));
    std::unique_ptr<devices::RandomSource> random;
    if (o.config.deterministic) {
        random = std::make_unique<devices::SeededRandom>(o.config.seed);
    } else {
        random = std::make_unique<devices::SecureRandom>();
    }
    m.install_device(devices::RANDOM_KEY,
                     std::make_unique<devices::RandomDevice>(std::move(random)));
    if (o.fs.empty()) return {};
    std::vector<std::filesystem::path> roots(o.fs.begin(), o.fs.end());
    auto sandbox = devices::Sandbox::open(roots);
    if (!sandbox) return std::unexpected(sandbox.error());
    auto host = std::make_unique<devices::HostDevice>();
    host->serve(devices::FS_KEY,
                std::make_unique<devices::FsDevice>(std::move(*sandbox), blob_dev));
    m.install_device(devices::HOST_KEY, std::move(host));
    return {};
}

// Whether a file is a shared object, ET_DYN: `run` then enters
// operating-system mode.
bool is_shared_object(const std::vector<std::byte>& bytes) {
    return bytes.size() >= 18 &&
           elf::ByteReader::load_le<std::uint16_t>(std::span{bytes}.subspan(16, 2)) == elf::ET_DYN;
}

// What the cache of native code did, for --stats.
std::string cache_line(const NativeCache::Report& r) {
    if (r.units_loaded == 0 && !r.problem.empty()) return "cache not used: " + r.problem;
    std::string line = std::to_string(r.units_loaded) + " units loaded from the cache, " +
                       std::to_string(r.bytes_written) + " bytes written to it";
    if (!r.problem.empty()) line += " (" + r.problem + ")";
    return line;
}

// Loads the files, static or in operating-system mode, and runs the machine.
int run_files(const Options& o, bool os, std::ostream& out, std::ostream& err) {
    Machine m{o.config};
    if (const auto r = install_devices(m, o, out, err); !r) {
        err << "furca-emu: --fs: " << r.error() << '\n' << usage();
        return EXIT_USAGE;
    }
    if (o.config.jit != Jit::off) {
        auto compiler = jit::make_compiler(o.config);
        if (compiler) {
            m.set_native_compiler(std::move(*compiler));
            if (!o.jit_cache.empty()) {
                m.set_native_cache(jit::make_cache({.dir = o.jit_cache,
                                                    .reachable = {o.fs.begin(), o.fs.end()},
                                                    .code_limit = o.config.jit_code_limit}));
            }
        } else if (o.config.jit == Jit::on) {
            err << "furca-emu: --jit on: " << compiler.error() << '\n' << usage();
            return EXIT_USAGE;
        }
    }
    LoadOptions load{.grant_all = o.grant_all, .lib_path = {}, .base_from = std::nullopt};
    for (const auto& dir : o.lib_path)
        load.lib_path.emplace_back(dir);
    Loader loader{m, std::move(load)};
    for (const std::string& path : o.files) {
        const auto bytes = read_file(path);
        if (!bytes) {
            err << "furca-emu: " << path << ": cannot read the file\n";
            return EXIT_LOAD;
        }
        const std::string name = std::filesystem::path(path).stem().string();
        const auto r = os || is_shared_object(*bytes) ? loader.load_program(*bytes, name)
                                                      : loader.load_image(*bytes, name);
        if (!r) {
            err << "furca-emu: " << path << ": " << r.error().to_string() << '\n';
            return EXIT_LOAD;
        }
    }
    bool aborted = false;
    m.set_audit_fn([&](const Audit& a) {
        aborted = true;
        err << abort_report(m, loader, a) << '\n';
    });
    if (o.trace) {
        m.set_trace_fn([&](Word ip, Word sp) { err << trace_line(m, ip, sp) << '\n'; });
    }
    const Signal sig = m.run_loop(o.max_steps);
    m.save_native_code();
    if (o.stats) {
        err << "furca-emu: " << m.last_steps() << " steps, " << m.instructions()
            << " instructions, " << m.gc_count() << " garbage collections\n";
        if (const NativeCompiler* native = m.native_compiler(); native != nullptr && !o.trace) {
            err << "furca-emu: " << m.native_instructions() << " native instructions, "
                << native->units() << " units compiled, " << native->code_bytes()
                << " bytes of native code\n";
            if (const NativeCache* cache = m.native_cache(); cache != nullptr) {
                err << "furca-emu: " << cache_line(cache->report()) << '\n';
            }
        }
    }
    if (m.last_stop() == Stop::limit) {
        err << "furca-emu: stopped after " << m.last_steps() << " steps\n";
        return EXIT_STEPS;
    }
    if (sig != fix(E_OK)) {
        const Error e = sig.is_fix() ? static_cast<Error>(sig.fix()) : E_FAIL;
        err << "furca-emu: the root sponsor signals " << error_name(e) << '\n';
        return EXIT_SIGNAL;
    }
    if (aborted && o.fail_on_abort) return EXIT_ABORT;
    return EXIT_IDLE;
}

int info(const Options& o, std::ostream& out, std::ostream& err) {
    const std::string& path = o.files.front();
    const auto bytes = read_file(path);
    if (!bytes) {
        err << "furca-emu: " << path << ": cannot read the file\n";
        return EXIT_LOAD;
    }
    if (const auto r = print_info(*bytes, out); !r) {
        err << "furca-emu: " << path << ": " << r.error().to_string() << '\n';
        return EXIT_LOAD;
    }
    return EXIT_IDLE;
}

}  // namespace

int run_cli(std::span<const std::string_view> args, std::ostream& out, std::ostream& err) {
    const auto options = parse_options(args);
    if (!options) {
        err << "furca-emu: " << options.error().message << '\n' << usage();
        return EXIT_USAGE;
    }
    if (options->help) {
        out << usage();
        return EXIT_IDLE;
    }
    switch (options->command) {
        case Command::run:
            return run_files(*options, false, out, err);
        case Command::info:
            return info(*options, out, err);
        case Command::os:
            return run_files(*options, true, out, err);
    }
    return EXIT_USAGE;
}

}  // namespace ufork::cli
