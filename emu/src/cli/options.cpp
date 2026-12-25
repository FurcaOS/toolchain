#include "ufork/cli/options.hpp"

#include <charconv>
#include <filesystem>
#include <optional>
#include <system_error>

namespace ufork::cli {

namespace {

std::unexpected<UsageError> usage_error(std::string message) {
    return std::unexpected(UsageError{std::move(message)});
}

// A non-negative integer in decimal or with 0x in hexadecimal.
std::optional<std::uint64_t> parse_number(std::string_view s) {
    int base = 10;
    if (s.starts_with("0x") || s.starts_with("0X")) {
        s.remove_prefix(2);
        base = 16;
    }
    std::uint64_t v = 0;
    const auto [end, ec] = std::from_chars(s.data(), s.data() + s.size(), v, base);
    if (s.empty() || ec != std::errc{} || end != s.data() + s.size()) return std::nullopt;
    return v;
}

constexpr std::uint64_t MAX_QUOTA = std::uint64_t{1} << 62;  // the largest positive fixnum + 1

}  // namespace

std::string usage() {
    return "usage: furca-emu run FILE [options]\n"
           "       furca-emu os FILE... [options]\n"
           "       furca-emu info FILE\n"
           "options:\n"
           "  --lib-path DIR            search DIR for libraries (repeatable)\n"
           "  --fs DIR                  let the file-system device use DIR (repeatable)\n"
           "  --rom-max N               ROM size in quads (default 1048576)\n"
           "  --ram-max N               maximum RAM in quads (default 4194304)\n"
           "  --ram-init N              initial RAM in quads (default 65536)\n"
           "  --quota MEM,EVENTS,CYCLES the root sponsor's quotas (default "
           "1048576,65536,16777216)\n"
           "  --refill always|never     refill the root sponsor on each run (default always)\n"
           "  --max-steps N             stop after N steps of the run loop\n"
           "  --deterministic           virtual clock, input read before the run\n"
           "  --seed N                  seed of the random device (default 0)\n"
           "  --grant-all               grant every installed device\n"
           "  --trace                   print each instruction on standard error\n"
           "  --jit auto|on|off         run hot code as native code (default off)\n"
           "  --jit-cache DIR           keep native code in DIR between runs; needs --jit\n"
           "  --stats                   print the steps and garbage collections of the run\n"
           "  --fail-on-abort           exit with 4 when a transaction aborts\n"
           "  --help                    print this text\n";
}

std::expected<Options, UsageError> parse_options(std::span<const std::string_view> args) {
    Options o;
    std::optional<Command> command;
    for (std::size_t i = 0; i < args.size(); ++i) {
        std::string_view arg = args[i];
        if (!arg.starts_with("--")) {
            if (!command) {
                if (arg == "run") {
                    command = Command::run;
                } else if (arg == "os") {
                    command = Command::os;
                } else if (arg == "info") {
                    command = Command::info;
                } else {
                    return usage_error("unknown command '" + std::string(arg) + "'");
                }
            } else {
                o.files.emplace_back(arg);
            }
            continue;
        }
        // --name=value or --name value
        std::string_view name = arg;
        std::optional<std::string_view> inline_value;
        if (const auto eq = arg.find('='); eq != std::string_view::npos) {
            name = arg.substr(0, eq);
            inline_value = arg.substr(eq + 1);
        }
        const auto flag = [&](bool& b) -> std::expected<void, UsageError> {
            if (inline_value) return usage_error(std::string(name) + " takes no value");
            b = true;
            return {};
        };
        const auto value = [&]() -> std::expected<std::string_view, UsageError> {
            if (inline_value) return *inline_value;
            if (i + 1 >= args.size()) return usage_error(std::string(name) + " needs a value");
            return args[++i];
        };
        const auto number = [&](std::uint64_t min,
                                std::uint64_t max) -> std::expected<std::uint64_t, UsageError> {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            const auto n = parse_number(*v);
            if (!n || *n < min || *n > max) {
                return usage_error(std::string(name) + ": '" + std::string(*v) +
                                   "' is not a number from " + std::to_string(min) + " to " +
                                   std::to_string(max));
            }
            return *n;
        };
        std::expected<void, UsageError> ok;
        const auto set = [&](auto& field, std::uint64_t min, std::uint64_t max) {
            const auto n = number(min, max);
            if (!n) {
                ok = std::unexpected(n.error());
            } else {
                field = static_cast<std::remove_reference_t<decltype(field)>>(*n);
            }
        };
        constexpr std::uint64_t BIG = std::uint64_t{1} << 60;
        if (name == "--help") {
            ok = flag(o.help);
        } else if (name == "--lib-path") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            o.lib_path.emplace_back(*v);
        } else if (name == "--fs") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            std::error_code ec;
            if (!std::filesystem::is_directory(std::filesystem::path{*v}, ec)) {
                return usage_error("--fs: '" + std::string(*v) + "' is not a directory");
            }
            o.fs.emplace_back(*v);
        } else if (name == "--rom-max") {
            set(o.config.rom_max, 32, BIG);
        } else if (name == "--ram-max") {
            set(o.config.ram_max, 32, BIG);
        } else if (name == "--ram-init") {
            set(o.config.ram_init, 16, BIG);
        } else if (name == "--quota") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            std::vector<std::uint64_t> q;
            std::string_view rest = *v;
            while (true) {
                const auto comma = rest.find(',');
                const auto n = parse_number(rest.substr(0, comma));
                if (!n || *n >= MAX_QUOTA) break;
                q.push_back(*n);
                if (comma == std::string_view::npos) break;
                rest.remove_prefix(comma + 1);
            }
            if (q.size() != 3) {
                return usage_error("--quota: '" + std::string(*v) +
                                   "' is not MEMORY,EVENTS,CYCLES");
            }
            o.config.quota_memory = static_cast<std::int64_t>(q[0]);
            o.config.quota_events = static_cast<std::int64_t>(q[1]);
            o.config.quota_cycles = static_cast<std::int64_t>(q[2]);
        } else if (name == "--refill") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            if (*v == "always") {
                o.config.refill = Refill::always;
            } else if (*v == "never") {
                o.config.refill = Refill::never;
            } else {
                return usage_error("--refill: '" + std::string(*v) + "' is not always or never");
            }
        } else if (name == "--jit") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            if (*v == "auto") {
                o.config.jit = Jit::automatic;
            } else if (*v == "on") {
                o.config.jit = Jit::on;
            } else if (*v == "off") {
                o.config.jit = Jit::off;
            } else {
                return usage_error("--jit: '" + std::string(*v) + "' is not auto, on or off");
            }
        } else if (name == "--jit-cache") {
            const auto v = value();
            if (!v) return std::unexpected(v.error());
            std::error_code ec;
            if (!std::filesystem::is_directory(std::filesystem::path{*v}, ec)) {
                return usage_error("--jit-cache: '" + std::string(*v) + "' is not a directory");
            }
            o.jit_cache = *v;
        } else if (name == "--max-steps") {
            set(o.max_steps, 1, BIG);
        } else if (name == "--deterministic") {
            ok = flag(o.config.deterministic);
        } else if (name == "--seed") {
            set(o.config.seed, 0, ~std::uint64_t{0});
        } else if (name == "--grant-all") {
            ok = flag(o.grant_all);
        } else if (name == "--trace") {
            ok = flag(o.trace);
        } else if (name == "--stats") {
            ok = flag(o.stats);
        } else if (name == "--fail-on-abort") {
            ok = flag(o.fail_on_abort);
        } else {
            return usage_error("unknown option '" + std::string(name) + "'");
        }
        if (!ok) return std::unexpected(ok.error());
    }
    if (o.help) return o;
    if (!command) return usage_error("no command");
    o.command = *command;
    if (o.command == Command::os ? o.files.empty() : o.files.size() != 1) {
        return usage_error(o.command == Command::os ? "os needs at least one file"
                                                    : "the command needs exactly one file");
    }
    if (o.config.ram_init > o.config.ram_max) {
        return usage_error("--ram-init " + std::to_string(o.config.ram_init) +
                           " is larger than --ram-max " + std::to_string(o.config.ram_max));
    }
    if (!o.jit_cache.empty() && o.config.jit == Jit::off) {
        return usage_error("--jit-cache needs --jit on or --jit auto");
    }
    if (o.config.jit == Jit::on && o.trace) {
        return usage_error("--jit on: --trace needs the interpreter");
    }
    return o;
}

}  // namespace ufork::cli
