// The file-system device behind the host device slot: metadata and file
// requests, and the requests of a file actor.
#include <catch2/catch_test_macros.hpp>

#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <string>

#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/devices/blob.hpp"
#include "ufork/devices/fs.hpp"
#include "ufork/devices/host.hpp"
#include "ufork/devices/keys.hpp"

using namespace ufork;
using test::Recorder;
namespace fs = std::filesystem;

namespace {

const Word REC = device_cap(test::RECORDER_KEY);

fs::path fresh(const std::string& name) {
    const auto d = fs::temp_directory_path() / ("furca-fsdev-" + std::to_string(::getpid())) / name;
    fs::remove_all(d);
    fs::create_directories(d);
    return fs::canonical(d);
}

void put(const fs::path& p, const std::string& text) {
    fs::create_directories(p.parent_path());
    std::ofstream{p, std::ios::binary} << text;
}

std::string slurp(const fs::path& p) {
    std::ifstream in{p, std::ios::binary};
    return {std::istreambuf_iterator<char>{in}, std::istreambuf_iterator<char>{}};
}

// A test device that holds words as collector roots.
class Keep final : public Device {
public:
    std::vector<Word> held;
    Status handle_event(DeviceContext&, const EventRef&) override { return {}; }
    void roots(std::vector<Word>& out) const override {
        out.insert(out.end(), held.begin(), held.end());
    }
};
constexpr std::int64_t KEEP_KEY = 8;

// A reply of a requestor: `#t,value` or `#f,error`.
struct Reply {
    bool ok = false;
    Word value = UNDEF;
};

struct Rig {
    Machine m;
    Recorder* rec = nullptr;
    devices::BlobDevice* blobs = nullptr;
    devices::HostDevice* host = nullptr;
    devices::FsDevice* fsdev = nullptr;
    Keep* keep = nullptr;
    Word dev = UNDEF;  // the proxy of the file-system device
    std::vector<Error> errors;

    explicit Rig(const fs::path& root, std::size_t blob_max = std::size_t{1} << 26) {
        auto b = std::make_unique<devices::BlobDevice>(blob_max);
        blobs = b.get();
        m.install_device(devices::BLOB_KEY, std::move(b));
        auto f =
            std::make_unique<devices::FsDevice>(devices::Sandbox::open({root}).value(), *blobs);
        fsdev = f.get();
        auto h = std::make_unique<devices::HostDevice>();
        h->serve(devices::FS_KEY, std::move(f));
        host = h.get();
        m.install_device(devices::HOST_KEY, std::move(h));
        auto r = std::make_unique<Recorder>();
        rec = r.get();
        m.install_device(test::RECORDER_KEY, std::move(r));
        m.set_audit_fn([this](const Audit& a) { errors.push_back(a.error); });
        DeviceContext ctx{m};
        dev = host->device_proxy(ctx, devices::FS_KEY).value();
        // The collector runs when the machine goes idle: a root keeps the
        // device's proxy, as a boot dictionary would.
        auto k = std::make_unique<Keep>();
        keep = k.get();
        keep->held.push_back(dev);
        m.install_device(KEEP_KEY, std::move(k));
    }

    Word blob(const std::string& text) {
        DeviceContext ctx{m};
        return blobs->make(ctx, {text.begin(), text.end()}).value();
    }
    std::string text(Word blob) const {
        const auto* bytes = blobs->find(m, blob);
        REQUIRE(bytes != nullptr);
        return {bytes->begin(), bytes->end()};
    }

    // Sends `to_cancel,callback,input` and gives the replies it produced.
    std::vector<Word> request_all(Word target, Word input) {
        const std::size_t before = rec->received.size();
        test::send(m, target, test::list(m, {UNDEF, REC}, input));
        REQUIRE(m.run_loop(0) == fix(E_OK));
        return {rec->received.begin() + static_cast<std::ptrdiff_t>(before), rec->received.end()};
    }
    Reply request(Word target, Word input) {
        const auto got = request_all(target, input);
        REQUIRE(got.size() == 1);
        REQUIRE(m.typeq(PAIR_T, got[0]));
        const Word ok = m.car(got[0]);
        REQUIRE((ok == TRUE || ok == FALSE));
        return {ok == TRUE, m.cdr(got[0])};
    }

    Reply meta(const std::string& path) {
        return request(dev, test::list(m, {fix(devices::FS_META)}, blob(path)));
    }
    Reply open(const std::string& path, bool create) {
        return request(dev,
                       test::list(m, {fix(devices::FS_FILE), blob(path)}, create ? TRUE : FALSE));
    }
    Word file(const std::string& path, bool create) {
        const Reply r = open(path, create);
        REQUIRE(r.ok);
        REQUIRE(r.value.is_cap());
        return r.value;
    }
    // The fs_size of a metadata reply.
    Num size_of(const std::string& path) {
        const Reply r = meta(path);
        REQUIRE(r.ok);
        REQUIRE(m.typeq(DICT_T, r.value));
        const Quad d = m.get(r.value);
        REQUIRE(d[X] == fix(devices::FS_SIZE));
        REQUIRE(d[Y].is_fix());
        return d[Y].fix();
    }
    Reply read(Word file, Num size) { return request(file, fix(size)); }
    Reply write(Word file, const std::string& text) { return request(file, blob(text)); }
    Reply seek(Word file, Num offset) {
        const Word input =
            m.reserve(Quad{PAIR_T, fix(devices::FS_BEGIN), fix(offset), UNDEF}).value();
        return request(file, input);
    }
};

}  // namespace

TEST_CASE("metadata gives the size, or #? for a missing file", "[devices][fs]") {
    const auto root = fresh("meta");
    put(root / "in" / "a.o", std::string(300, 'x'));
    Rig r{root};
    CHECK(r.size_of("in/a.o") == 300);
    const Reply missing = r.meta("in/b.o");
    CHECK(missing.ok);
    CHECK(missing.value == UNDEF);
    CHECK(r.errors.empty());
}

TEST_CASE("opening a file gives a host proxy, or an error", "[devices][fs]") {
    const auto root = fresh("open");
    put(root / "in" / "a.o", "abc");
    Rig r{root};
    const Word f = r.file("in/a.o", false);
    CHECK(r.m.get(Machine::cap_to_ptr(f))[X] == device_cap(devices::HOST_KEY));
    CHECK(r.fsdev->open_files() == 1);
    CHECK_FALSE(r.open("in/b.o", false).ok);  // missing, not created
    CHECK_FALSE(fs::exists(root / "in" / "b.o"));
    CHECK(r.open("in/b.o", true).ok);
    CHECK(fs::exists(root / "in" / "b.o"));
    CHECK(r.errors.empty());
}

TEST_CASE("paths that leave the directory fail", "[devices][fs]") {
    const auto root = fresh("escape");
    put(root.parent_path() / "secret", "s");
    Rig r{root};
    CHECK_FALSE(r.open("../secret", false).ok);
    CHECK_FALSE(r.open("../secret2", true).ok);
    CHECK_FALSE(fs::exists(root.parent_path() / "secret2"));
    CHECK_FALSE(r.meta("../secret").ok);
    CHECK(r.fsdev->open_files() == 0);
}

TEST_CASE("a file is read in pieces to its end", "[devices][fs]") {
    const auto root = fresh("pieces");
    std::string data;
    for (int i = 0; i < 10000; ++i)
        data.push_back(static_cast<char>(i * 7 % 251));
    put(root / "big", data);
    Rig r{root};
    const Word f = r.file("big", false);
    std::string got;
    int reads = 0;
    for (;;) {
        const Reply piece = r.read(f, 4096);
        REQUIRE(piece.ok);
        if (piece.value == NIL) break;
        got += r.text(piece.value);
        ++reads;
    }
    CHECK(reads == 3);
    CHECK(got == data);
    CHECK(r.read(f, 4096).value == NIL);  // stays at the end
    const Reply none = r.read(f, 0);      // a read of nothing is an empty blob
    REQUIRE(none.ok);
    CHECK(r.text(none.value).empty());
    CHECK(r.errors.empty());
}

TEST_CASE("a read is bounded by the file and by the blob device", "[devices][fs]") {
    const auto root = fresh("bounded");
    put(root / "a", "abcdef");
    put(root / "big", std::string(100, 'b'));
    Rig r{root, 64};
    const Word a = r.file("a", false);
    const Reply huge = r.read(a, Num{1} << 60);  // no host buffer of that size
    REQUIRE(huge.ok);
    CHECK(r.text(huge.value) == "abcdef");
    const Word big = r.file("big", false);
    CHECK_FALSE(r.read(big, 100).ok);  // beyond the blob device's cap
    const Reply part = r.read(big, 50);
    REQUIRE(part.ok);
    CHECK(r.text(part.value).size() == 50);
    CHECK(r.errors.empty());
}

TEST_CASE("writing, seeking, truncating and reading back", "[devices][fs]") {
    const auto root = fresh("write");
    Rig r{root};
    const Word f = r.file("out.elf", true);
    const Reply w = r.write(f, std::string(100, 'a'));
    CHECK(w.ok);
    CHECK(w.value == UNDEF);
    CHECK(r.size_of("out.elf") == 100);

    const Reply in = r.seek(f, 10);
    CHECK(in.ok);
    CHECK(in.value == TRUE);
    CHECK(r.write(f, "hello").ok);
    CHECK(r.seek(f, 8).value == TRUE);
    CHECK(r.text(r.read(f, 9).value) == "aahelloaa");

    const Reply past = r.seek(f, 500);  // clamped to the end
    CHECK(past.ok);
    CHECK(past.value == FALSE);
    CHECK(r.read(f, 1).value == NIL);

    CHECK(r.seek(f, 15).value == TRUE);
    const Reply t = r.request(f, NIL);  // truncate at the cursor
    CHECK(t.ok);
    CHECK(t.value == UNDEF);
    CHECK(r.size_of("out.elf") == 15);
    CHECK(slurp(root / "out.elf") == "aaaaaaaaaahello");
    CHECK(r.errors.empty());
}

TEST_CASE("malformed requests are refused", "[devices][fs]") {
    const auto root = fresh("malformed");
    put(root / "a", "abc");
    Rig r{root};
    CHECK(r.request_all(r.dev, test::list(r.m, {fix(7)}, r.blob("a"))).empty());  // no such kind
    CHECK(
        r.request_all(r.dev, test::list(r.m, {fix(devices::FS_META)}, fix(3))).empty());  // no blob
    const Word f = r.file("a", false);
    CHECK(r.request_all(f, fix(-1)).empty());  // negative size
    const Word other_origin = r.m.reserve(Quad{PAIR_T, fix(5), fix(0), UNDEF}).value();
    CHECK(r.request_all(f, other_origin).empty());
    CHECK(r.errors == std::vector<Error>{E_BOUNDS, E_NOT_CAP, E_BOUNDS, E_BOUNDS});
}

// Every request completes within the event that carries it, so a second
// request never finds the file busy: the next one sees the finished first.
TEST_CASE("requests to one file run one after another", "[devices][fs]") {
    const auto root = fresh("sequence");
    put(root / "a", "abcdef");
    Rig r{root};
    const Word f = r.file("a", false);
    const std::size_t before = r.rec->received.size();
    test::send(r.m, f, test::list(r.m, {UNDEF, REC}, fix(3)));
    test::send(r.m, f, test::list(r.m, {UNDEF, REC}, fix(3)));
    REQUIRE(r.m.run_loop(0) == fix(E_OK));
    REQUIRE(r.rec->received.size() == before + 2);
    CHECK(r.text(r.m.cdr(r.rec->received[before])) == "abc");
    CHECK(r.text(r.m.cdr(r.rec->received[before + 1])) == "def");
}

TEST_CASE("a file is closed when its proxy is collected", "[devices][fs]") {
    const auto root = fresh("close");
    put(root / "a", "abc");
    Rig r{root};
    (void)r.file("a", false);
    CHECK(r.fsdev->open_files() == 1);
    r.rec->received.clear();  // the reply held the proxy
    r.m.gc_collect();
    CHECK(r.fsdev->open_files() == 0);
    CHECK(r.host->live_proxies() == 1);  // the device's own proxy
}
