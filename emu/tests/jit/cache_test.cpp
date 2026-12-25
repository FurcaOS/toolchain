// Native code that outlives its machine: handing it over, and the files that
// keep it (emulator design §7.6, *Cache*).
#include <catch2/catch_test_macros.hpp>

#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#include "support/jit_programs.hpp"
#include "support/memory_cache.hpp"
#include "ufork/devices/sandbox.hpp"
#include "ufork/jit/cache.hpp"

#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

using namespace ufork;
using test::loop;
using test::machine;
using test::QuadBuilder;
using test::small;
using test::start;
namespace fs = std::filesystem;

namespace {

// A directory of its own for each test case, with mode 0700.
struct Dir {
    fs::path path;
    Dir() {
        std::string name = (fs::temp_directory_path() / "furca-cache-XXXXXX").string();
        REQUIRE(::mkdtemp(name.data()) != nullptr);
        path = fs::canonical(name);
    }
    Dir(const Dir&) = delete;
    Dir& operator=(const Dir&) = delete;
    ~Dir() {
        ::chmod(path.c_str(), 0700);
        std::error_code ec;
        fs::remove_all(path, ec);
    }
    [[nodiscard]] std::vector<fs::path> files() const {
        std::vector<fs::path> out;
        for (const auto& e : fs::directory_iterator(path))
            out.push_back(e.path());
        return out;
    }
    [[nodiscard]] fs::path only() const {
        const auto all = files();
        REQUIRE(all.size() == 1);
        return all.front();
    }
};

using Bytes = std::vector<std::byte>;
Bytes slurp(const fs::path& p) {
    std::ifstream f(p, std::ios::binary);
    std::vector<char> chars((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    Bytes bytes(chars.size());
    if (!chars.empty()) std::memcpy(bytes.data(), chars.data(), chars.size());
    return bytes;
}
void spill(const fs::path& p, const Bytes& bytes) {
    std::ofstream f(p, std::ios::binary | std::ios::trunc);
    f.write(reinterpret_cast<const char*>(bytes.data()),
            static_cast<std::streamsize>(bytes.size()));
}
jit::CacheHeader header(const Bytes& file) {
    jit::CacheHeader h;
    std::memcpy(&h, file.data(), sizeof h);
    return h;
}
// Puts a header in front, with the checksum that then is right.
void seal(Bytes& file, jit::CacheHeader h) {
    h.checksum = 0;
    const auto seed = jit::checksum(std::as_bytes(std::span{&h, 1}), 0);
    h.checksum = jit::checksum(std::span{file}.subspan(sizeof h), seed);
    std::memcpy(file.data(), &h, sizeof h);
}

struct Run {
    NativeCache::Report report;
    std::int64_t compiled = 0;
    std::int64_t instructions = 0;
};
jit::CacheOptions options(const fs::path& dir, const Config& c = small()) {
    return {.dir = dir, .reachable = {}, .code_limit = c.jit_code_limit};
}
// Runs a program to its end with a cache.
Run run(const jit::CacheOptions& o, const QuadBuilder& b, const Config& c = small()) {
    auto m = machine(c);
    m->set_native_cache(jit::make_cache(o));
    start(*m, b);
    CHECK(m->run_loop(0) == fix(E_OK));
    m->save_native_code();
    return {m->native_cache()->report(), m->native_compiler()->units(), m->instructions()};
}

// Whether a cache finds native code for a ROM.
bool found(const jit::CacheOptions& o, std::span<const Quad> rom,
           std::span<const RomRange> ranges = {}) {
    bool taken = false;
    jit::make_cache(o)->load(rom, ranges, [&](const NativeSnapshot&) { return taken = true; });
    return taken;
}
std::vector<Quad> rom_of(const QuadBuilder& b) {
    Machine m{small()};
    b.load(m);
    return {m.rom().begin(), m.rom().end()};
}
// Something to write for any ROM; it is never executed.
void save(const jit::CacheOptions& o, std::span<const Quad> rom,
          std::span<const RomRange> ranges = {}) {
    const std::array<std::uint32_t, 3> code{1, 2, 3};
    const std::array<NativeEntry, 1> entries{{{.quad = 16, .code = 1, .min_steps = 1}}};
    const std::array<std::uint8_t, 2> costs{1, 0};
    jit::make_cache(o)->save(rom, ranges, {.code = code, .entries = entries, .costs = costs});
}

constexpr std::array<fs::perms, 2> OPEN{fs::perms::group_write, fs::perms::others_write};

}  // namespace

// --- Between machines ----------------------------------------------------------------

TEST_CASE("a second machine runs the units of the first", "[jit][cache]") {
    for (const int actors : {1, 3}) {
        const auto stored = std::make_shared<test::Stored>();
        auto first = machine(small());
        first->set_native_cache(std::make_unique<test::MemoryCache>(stored));
        start(*first, loop(1000), actors);
        CHECK(first->run_loop(0) == fix(E_OK));
        CHECK(first->native_compiler()->units() > 0);
        first->save_native_code();
        const test::Pair p = test::run_both(
            small(), [&](Machine& m) { start(m, loop(1000), actors); }, 1000000, 0,
            std::make_unique<test::MemoryCache>(stored));
        if (p.difference) FAIL(*p.difference);
        CHECK(p.jit->m.native_cache()->report().units_loaded > 0);
        CHECK(p.jit->m.native_compiler()->units() == 0);
        CHECK(p.jit->m.native_instructions() > p.jit->m.instructions() * 99 / 100);
    }
}

TEST_CASE("a machine takes over all native code or none", "[jit][cache]") {
    const auto good = std::make_shared<test::Stored>();
    auto first = machine(small());
    first->set_native_cache(std::make_unique<test::MemoryCache>(good));
    start(*first, loop(1000));
    CHECK(first->run_loop(0) == fix(E_OK));
    first->save_native_code();
    REQUIRE(good->entries.size() > 1);
    const auto refused = [&](auto&& change) {
        const auto bad = std::make_shared<test::Stored>(*good);
        change(*bad);
        const test::Pair p = test::run_both(
            small(), [](Machine& m) { start(m, loop(1000)); }, 1000000, 0,
            std::make_unique<test::MemoryCache>(bad));
        if (p.difference) FAIL(*p.difference);
        CHECK(p.jit->m.native_cache()->report().units_loaded == 0);
        CHECK(p.jit->m.native_compiler()->units() > 0);
    };
    using test::Stored;
    const auto unit = [](Stored& s) -> NativeEntry& {
        return *std::ranges::find_if(s.entries, [](const NativeEntry& e) { return e.code != 0; });
    };
    refused([](Stored& s) { s.entries.back().quad = 1U << 30; });
    refused([](Stored& s) { std::swap(s.entries.front(), s.entries.back()); });
    refused([&](Stored& s) { unit(s).code = static_cast<std::uint32_t>(s.code.size()); });
    refused([&](Stored& s) { unit(s).min_steps = 0; });
    refused([&](Stored& s) { unit(s).min_steps = 65; });
    refused([&](Stored& s) { unit(s).no_native = 1; });
    refused([](Stored& s) { s.code.front() ^= 1; });  // the shared code
    refused([](Stored& s) { s.code.resize(1); });
    refused([](Stored& s) { s.code.resize(1U << 20); });  // more than the limit
}

// --- Build id --------------------------------------------------------------------------

TEST_CASE("the build id is the one in the executable", "[jit][cache]") {
    const auto id = jit::build_id();
    REQUIRE(id.size() >= 16);
    std::string hex;
    for (const std::byte b : id) {
        std::array<char, 3> two{};
        std::snprintf(two.data(), two.size(), "%02x", std::to_integer<unsigned>(b));
        hex += two.data();
    }
#ifdef __APPLE__
    std::array<char, 4096> self{};
    std::uint32_t size = self.size();
    REQUIRE(::_NSGetExecutablePath(self.data(), &size) == 0);
    const std::string command = "otool -l '" + std::string{self.data()} + "' 2>/dev/null";
#else
    const std::string self = fs::read_symlink("/proc/self/exe").string();
    const std::string command = "readelf -n '" + self + "' 2>/dev/null";
#endif
    std::string text;
    FILE* pipe = ::popen(command.c_str(), "r");
    REQUIRE(pipe != nullptr);
    std::array<char, 4096> part{};
    while (const std::size_t n = std::fread(part.data(), 1, part.size(), pipe))
        text.append(part.data(), n);
    if (::pclose(pipe) != 0) SKIP("no tool that shows the build id");
    std::erase(text, '-');
    for (char& c : text)
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    CHECK(text.find(hex) != std::string::npos);
}

TEST_CASE("without a build id there is no cache", "[jit][cache]") {
    const Dir dir;
    jit::CacheOptions o = options(dir.path);
    o.build.clear();
    const Run r = run(o, loop(100));
    CHECK(r.report.problem == "the emulator has no build id");
    CHECK(dir.files().empty());
}

// --- The file ---------------------------------------------------------------------------

TEST_CASE("a second run uses the file of the first and does not write", "[jit][cache]") {
    const Dir dir;
    const Run cold = run(options(dir.path), loop(1000));
    CHECK(cold.report.units_loaded == 0);
    CHECK(cold.report.problem.empty());
    const auto file = dir.only();
    CHECK(cold.report.bytes_written == static_cast<std::int64_t>(fs::file_size(file)));
    CHECK(fs::status(file).permissions() == (fs::perms::owner_read | fs::perms::owner_write));
    const Bytes before = slurp(file);
    const Run warm = run(options(dir.path), loop(1000));
    CHECK(warm.report.units_loaded == cold.compiled);
    CHECK(warm.report.bytes_written == 0);
    CHECK(warm.compiled == 0);
    CHECK(warm.instructions == cold.instructions);
    CHECK(slurp(dir.only()) == before);
}

TEST_CASE("a damaged file is a miss", "[jit][cache]") {
    const Dir dir;
    const std::array<RomRange, 1> ranges{{{.base = 16, .quads = 8, .id = 0}}};
    const auto rom = rom_of(loop(5));
    save(options(dir.path), rom, ranges);
    const auto file = dir.only();
    const Bytes good = slurp(file);
    REQUIRE(found(options(dir.path), rom, ranges));
    for (std::size_t length = 0; length < good.size(); ++length) {
        spill(file, Bytes(good.begin(), good.begin() + static_cast<std::ptrdiff_t>(length)));
        if (found(options(dir.path), rom, ranges)) FAIL("found with " << length << " bytes");
    }
    Bytes longer = good;
    longer.resize(good.size() + 8);
    spill(file, longer);
    CHECK_FALSE(found(options(dir.path), rom, ranges));
    for (std::size_t i = 0; i < good.size(); ++i) {
        for (const auto bit : {std::byte{1}, std::byte{0x80}}) {
            Bytes bad = good;
            bad[i] ^= bit;
            spill(file, bad);
            if (found(options(dir.path), rom, ranges)) FAIL("found with byte " << i << " changed");
        }
    }
    spill(file, good);
    CHECK(found(options(dir.path), rom, ranges));
}

TEST_CASE("a run replaces a damaged file", "[jit][cache]") {
    const Dir dir;
    (void)run(options(dir.path), loop(1000));
    const Bytes good = slurp(dir.only());
    Bytes bad = good;
    bad.back() ^= std::byte{1};
    bad.pop_back();
    spill(dir.only(), bad);
    const Run r = run(options(dir.path), loop(1000));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.report.bytes_written > 0);
    CHECK(run(options(dir.path), loop(1000)).report.units_loaded > 0);
}

TEST_CASE("a file for something else is a miss, whatever its name", "[jit][cache]") {
    const Dir dir;
    const std::array<RomRange, 1> ranges{{{.base = 16, .quads = 8, .id = 0}}};
    const auto rom = rom_of(loop(5));
    save(options(dir.path), rom, ranges);
    const auto file = dir.only();
    const Bytes good = slurp(file);
    const auto miss = [&](auto&& change) {
        Bytes bad = good;
        jit::CacheHeader h = header(good);
        change(bad, h);
        seal(bad, h);
        spill(file, bad);
        CHECK_FALSE(found(options(dir.path), rom, ranges));
    };
    Bytes same = good;
    seal(same, header(good));
    CHECK(same == good);
    using H = jit::CacheHeader;
    miss([](Bytes&, H& h) { h.build[3] ^= std::byte{1}; });
    miss([](Bytes&, H& h) { h.code_limit *= 2; });
    miss([](Bytes&, H& h) { ++h.format; });
    miss([](Bytes& b, H&) { b[sizeof(H) + 16 * sizeof(Quad) + 9] ^= std::byte{1}; });  // ROM
    miss([](Bytes& b, H& h) { b[sizeof(H) + h.rom * sizeof(Quad) + 8] ^= std::byte{1}; });
    miss([](Bytes&, H& h) { ++h.entries; });
    miss([](Bytes&, H& h) { h.entries = ~std::uint64_t{0} / 16; });
    miss([](Bytes&, H& h) { h.code = ~std::uint64_t{0} / 4; });
    miss([](Bytes&, H& h) { h.costs = ~std::uint64_t{0} - 3; });

    // The same through the names.
    spill(file, good);
    CHECK(found(options(dir.path), rom, ranges));
    auto other = rom;
    other[17][Y] = fix(6);
    CHECK_FALSE(found(options(dir.path), other, ranges));
    CHECK_FALSE(found(options(dir.path), rom));
    jit::CacheOptions o = options(dir.path);
    o.build[0] ^= std::byte{1};
    CHECK_FALSE(found(o, rom, ranges));
    o = options(dir.path);
    o.code_limit *= 2;
    CHECK_FALSE(found(o, rom, ranges));
}

TEST_CASE("a changed program does not get the native code of the old one", "[jit][cache]") {
    const Dir dir;
    (void)run(options(dir.path), loop(1000));
    const Run r = run(options(dir.path), loop(1001));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.instructions == 2 + 1001 * 14 + 3);
}

// --- Trust --------------------------------------------------------------------------------

TEST_CASE("a directory that others can write is not used", "[jit][cache][trust]") {
    for (const fs::perms p : OPEN) {
        const Dir dir;
        (void)run(options(dir.path), loop(1000));
        fs::permissions(dir.path, p, fs::perm_options::add);
        const Run r = run(options(dir.path), loop(1000));
        CHECK(r.report.units_loaded == 0);
        CHECK(r.report.problem == "others can write to the directory");
        const Run other = run(options(dir.path), loop(1001));
        CHECK(other.report.bytes_written == 0);
        CHECK(dir.files().size() == 1);
    }
}

TEST_CASE("a file that others can write is not used", "[jit][cache][trust]") {
    for (const fs::perms p : OPEN) {
        const Dir dir;
        (void)run(options(dir.path), loop(1000));
        fs::permissions(dir.only(), p, fs::perm_options::add);
        const Run r = run(options(dir.path), loop(1000));
        CHECK(r.report.units_loaded == 0);
        CHECK(r.report.problem == "others can write to the file");
    }
}

TEST_CASE("a link in the directory is not followed", "[jit][cache][trust]") {
    const Dir dir;
    const Dir elsewhere;
    (void)run(options(dir.path), loop(1000));
    const auto file = dir.only();
    const auto moved = elsewhere.path / "file";

    fs::create_hard_link(file, moved);
    Run r = run(options(dir.path), loop(1000));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.report.problem == "the file is no regular file with one link");

    fs::remove(file);
    fs::create_symlink(moved, file);
    r = run(options(dir.path), loop(1000));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.report.problem == "the file is a symbolic link");

    fs::remove(file);
    REQUIRE(::mkfifo(file.c_str(), 0600) == 0);
    r = run(options(dir.path), loop(1000));
    CHECK(r.report.problem == "the file is no regular file with one link");
}

// An earlier run without a cache may have had the directory within reach, so
// the file-system device keeps away from the files of any cache.
TEST_CASE("a program cannot open the files of a cache", "[jit][cache][trust]") {
    const Dir dir;
    (void)run(options(dir.path), loop(1000));
    const std::string name = dir.only().filename().string();
    const auto sandbox = devices::Sandbox::open({dir.path});
    REQUIRE(sandbox);
    std::string upper = name;
    std::ranges::transform(upper, upper.begin(), [](unsigned char c) { return std::toupper(c); });
    // HFS+ ignores U+200C in names.
    const std::string invisible = "fur\u200cca-" + name.substr(6);
    for (const std::string& n :
         {name, upper, invisible, name + ".tmp-1", std::string{"furca-0123456789abcdef.jit"}}) {
        for (const bool create : {false, true}) {
            const auto file = sandbox->open_file(n, create);
            REQUIRE(!file);
            CHECK(file.error().error == EACCES);
        }
    }
    CHECK(dir.files().size() == 1);
    CHECK(sandbox->open_file("furca-notes.txt", true));
}

#ifdef __APPLE__
// The mode does not show who else an access control list lets write.
TEST_CASE("an access control list that lets others write is noticed", "[jit][cache][trust]") {
    const auto chmod = [](const std::string& acl, const fs::path& p) {
        // NOLINTNEXTLINE(concurrency-mt-unsafe)
        return std::system(("/bin/chmod +a '" + acl + "' '" + p.string() + "'").c_str());
    };
    const Dir dir;
    (void)run(options(dir.path), loop(1000));
    REQUIRE(chmod("everyone deny delete", dir.path) == 0);
    CHECK(run(options(dir.path), loop(1000)).report.units_loaded > 0);

    REQUIRE(chmod("everyone allow write", dir.only()) == 0);
    Run r = run(options(dir.path), loop(1000));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.report.problem == "an access control list opens the file to others");

    REQUIRE(chmod("everyone allow add_file", dir.path) == 0);
    r = run(options(dir.path), loop(1000));
    CHECK(r.report.units_loaded == 0);
    CHECK(r.report.problem == "an access control list opens the directory to others");
}
#endif

TEST_CASE("a directory within reach of the program is not used", "[jit][cache][trust]") {
    const Dir top;
    const auto cache = top.path / "a" / "cache";
    fs::create_directories(cache / "below");
    fs::create_directories(top.path / "b");
    fs::create_directories(top.path / "a" / "cache2");
    fs::create_symlink(cache, top.path / "b" / "link");
    fs::create_symlink(top.path / "a", top.path / "to-a");
    const auto used = [&](const fs::path& dir, const fs::path& reachable) {
        jit::CacheOptions o = options(dir);
        o.reachable = {top.path / "b", reachable};
        const Run r = run(o, loop(1000));
        CHECK(r.report.problem.empty() == (r.report.bytes_written > 0));
        for (const auto& e : fs::directory_iterator(cache))
            if (e.is_regular_file()) fs::remove(e);
        return r.report.problem.empty();
    };
    CHECK(used(cache, top.path / "b"));
    CHECK(used(cache, top.path / "a" / "cache2"));  // only begins like it
    CHECK_FALSE(used(cache, cache));
    CHECK_FALSE(used(cache, top.path / "a"));
    CHECK_FALSE(used(cache, top.path));
    CHECK_FALSE(used(cache, "/"));
    CHECK_FALSE(used(cache, cache / "below"));
    CHECK_FALSE(used(cache, top.path / "to-a"));
    CHECK_FALSE(used(top.path / "b" / "link", top.path / "a"));
    CHECK_FALSE(used(cache, top.path / "missing"));
}

// --- Writing --------------------------------------------------------------------------------

TEST_CASE("the cache grows over runs that use other code", "[jit][cache]") {
    // The message says which of two pieces runs. `actor self` is left to the
    // interpreter, so what follows it is a unit of its own, compiled only
    // when it is reached.
    QuadBuilder b;
    b.label("beh").op(Op::msg, fix(0)).op(Op::if_, "second");
    b.op(Op::actor, ActorOp::self).push(fix(1)).push(fix(2)).op(Op::alu, AluOp::add);
    b.op(Op::drop, fix(2)).end_commit();
    b.label("second").op(Op::actor, ActorOp::self).push(fix(1)).push(fix(2));
    b.op(Op::alu, AluOp::sub).op(Op::pick, fix(1)).op(Op::pair, fix(1));
    b.op(Op::drop, fix(2)).end_commit();
    const Dir dir;
    const auto run_with = [&](Word message) {
        auto m = machine(small());
        m->set_native_cache(jit::make_cache(options(dir.path)));
        b.load(*m);
        test::send(*m, test::make_actor(*m, b.at("beh")), message);
        CHECK(m->run_loop(0) == fix(E_OK));
        m->save_native_code();
        return Run{m->native_cache()->report(), m->native_compiler()->units(), 0};
    };
    const Run one = run_with(ufork::FALSE);
    const Run two = run_with(ufork::TRUE);
    CHECK(two.report.units_loaded == one.compiled);
    CHECK(two.compiled > 0);
    CHECK(two.report.bytes_written > one.report.bytes_written);
    CHECK(run_with(ufork::FALSE).compiled == 0);
    const Run again = run_with(ufork::TRUE);
    CHECK(again.compiled == 0);
    CHECK(again.report.bytes_written == 0);
}

TEST_CASE("only enough growth is written, and not too much code", "[jit][cache]") {
    const Dir dir;
    const auto rom = rom_of(loop(5));
    const std::vector<std::uint32_t> code(1U << 18);
    const std::array<NativeEntry, 1> entries{{{.quad = 16, .code = 1, .min_steps = 1}}};
    const auto written = [&](std::size_t words, std::size_t limit) {
        jit::CacheOptions o = options(dir.path);
        o.code_limit = limit;
        const auto cache = jit::make_cache(o);
        cache->load(rom, {}, [](const NativeSnapshot&) { return true; });
        cache->save(rom, {},
                    {.code = std::span{code}.first(words), .entries = entries, .costs = {}});
        return cache->report().bytes_written > 0;
    };
    constexpr std::size_t LIMIT = 1U << 18;
    CHECK(written(1600, LIMIT));
    CHECK_FALSE(written(1699, LIMIT));
    CHECK(written(1700, LIMIT));
    CHECK(written(LIMIT / 4 / 4 * 3, LIMIT));
    CHECK_FALSE(written(LIMIT / 2 / 4 / 4 * 3 + 1, LIMIT / 2));
}

TEST_CASE("nothing is written after ROM changed", "[jit][cache]") {
    const Dir dir;
    for (const bool warm : {false, true}) {
        auto m = machine(small());
        m->set_native_cache(jit::make_cache(options(dir.path)));
        start(*m, loop(1000));
        CHECK(m->run_loop(500) == UNDEF);
        CHECK((m->native_cache()->report().units_loaded > 0) == warm);
        const std::array<Quad, 1> more{Quad{TYPE_T, fix(1), UNDEF, UNDEF}};
        REQUIRE(m->rom_write(m->rom_size(), more) == E_OK);
        CHECK(m->run_loop(0) == fix(E_OK));
        CHECK(m->native_compiler()->units() > 0);
        m->save_native_code();
        CHECK(m->native_cache()->report().bytes_written == 0);
        CHECK(dir.files().size() == (warm ? 1 : 0));
        if (!warm) (void)run(options(dir.path), loop(1000));
    }
}

TEST_CASE("a directory without write permission changes nothing", "[jit][cache]") {
    if (::geteuid() == 0) SKIP("root can write everywhere");
    const Dir dir;
    fs::permissions(dir.path, fs::perms::owner_read | fs::perms::owner_exec);
    const Run r = run(options(dir.path), loop(1000));
    CHECK(r.report.bytes_written == 0);
    CHECK(r.report.problem.starts_with("cannot write: "));
    CHECK(dir.files().empty());
}

TEST_CASE("a write that fails halfway leaves no file", "[jit][cache]") {
    // Like a full disk: files may have 100 bytes at most.
    const Dir dir;
    rlimit before{};
    REQUIRE(::getrlimit(RLIMIT_FSIZE, &before) == 0);
    const auto handler = std::signal(SIGXFSZ, SIG_IGN);
    rlimit low = before;
    low.rlim_cur = 100;
    REQUIRE(::setrlimit(RLIMIT_FSIZE, &low) == 0);
    const Run r = run(options(dir.path), loop(1000));
    REQUIRE(::setrlimit(RLIMIT_FSIZE, &before) == 0);
    std::signal(SIGXFSZ, handler);
    CHECK(r.report.bytes_written == 0);
    CHECK(r.report.problem.starts_with("cannot write: "));
    CHECK(dir.files().empty());
}

// --- Old files ----------------------------------------------------------------------------------

TEST_CASE("the files used least recently are deleted", "[jit][cache]") {
    const Dir dir;
    const auto name = [](int i) {
        return "furca-00000000000000" + std::to_string(10 + i) + ".jit";
    };
    const auto now = fs::file_time_type::clock::now();
    const auto put = [&](const std::string& file, std::chrono::minutes age) {
        spill(dir.path / file, Bytes(8));
        fs::last_write_time(dir.path / file, now - age);
    };
    for (int i = 0; i < 20; ++i)
        put(name(i), std::chrono::minutes{100 - i});  // the first is the oldest
    const std::vector<std::string> foreign{"notes.txt", "furca-0000000000000010.jit.bak",
                                           "furca-000000000000001G.jit", "furca-10.jit",
                                           "furca-0000000000000010.jit.tmp-x"};
    for (const auto& f : foreign)
        put(f, std::chrono::hours{1000});
    const std::string left = name(0) + ".tmp-123";
    const std::string running = name(1) + ".tmp-124";
    put(left, std::chrono::hours{2});
    put(running, std::chrono::minutes{1});

    const Run r = run(options(dir.path), loop(1000));
    CHECK(r.report.bytes_written > 0);
    for (int i = 0; i < 20; ++i)
        CHECK(fs::exists(dir.path / name(i)) == (i >= 5));
    for (const auto& f : foreign)
        CHECK(fs::file_size(dir.path / f) == 8);
    CHECK_FALSE(fs::exists(dir.path / left));
    CHECK(fs::exists(dir.path / running));
    CHECK(dir.files().size() == 16 + foreign.size() + 1);
}

TEST_CASE("loading a file makes it the most recently used", "[jit][cache]") {
    const Dir dir;
    (void)run(options(dir.path), loop(1000));
    const auto file = dir.only();
    const auto old = fs::file_time_type::clock::now() - std::chrono::hours{5};
    fs::last_write_time(file, old);
    (void)run(options(dir.path), loop(1000));
    const bool recent = fs::last_write_time(file) > old + std::chrono::hours{4};
    CHECK(recent);
}
