#include <catch2/catch_test_macros.hpp>

#include <cstring>
#include <sstream>

#include "support/hello_image.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/devices/host.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

constexpr std::size_t SEGMENT = 0xc0;  // the file offset of quad 0

void poke_word(std::vector<std::byte>& f, Raw quad, std::size_t field, Word w) {
    std::memcpy(f.data() + SEGMENT + quad * 32 + field * 8, &w.raw, 8);
}

struct Run {
    std::ostringstream out;
    Machine m;
    Loader loader{m};
    std::vector<Audit> audits;
    std::vector<std::string> reasons;

    Run() {
        m.install_device(0, std::make_unique<devices::DebugDevice>(out));
        m.set_audit_fn([this](const Audit& a) {
            audits.push_back(a);
            reasons.push_back(format_value(m, a.reason));
        });
    }
};

std::string load_error(const std::vector<std::byte>& f) {
    Run r;
    const auto res = r.loader.load_image(f);
    REQUIRE_FALSE(res);
    CHECK(r.m.rom_size() == ROM_BASE_OFS);  // unchanged
    CHECK_FALSE(r.m.e_first().is_ram());
    return res.error().to_string();
}

bool has(const std::string& s, const std::string& part) {
    return s.find(part) != std::string::npos;
}

// A dynamic device that does nothing, served as the file-system device.
class Idle final : public devices::DynamicDevice {
public:
    Status handle_event(devices::HostContext&, Num, const EventRef&) override { return {}; }
};

devices::HostDevice& install_host(Machine& m) {
    auto h = std::make_unique<devices::HostDevice>();
    h->serve(devices::FS_KEY, std::make_unique<Idle>());
    devices::HostDevice& host = *h;
    m.install_device(devices::HOST_KEY, std::move(h));
    return host;
}

// The keys and capabilities of a boot message.
std::vector<std::pair<Word, Word>> entries(const Machine& m, Word dict) {
    std::vector<std::pair<Word, Word>> out;
    for (Word d = dict; m.typeq(DICT_T, d); d = m.z(d))
        out.emplace_back(m.x(d), m.y(d));
    return out;
}

}  // namespace

TEST_CASE("corrupt reserved quad", "[loader][boot]") {
    auto f = elf::write_image(test::hello_image());
    poke_word(f, 3, X, fix(1));
    CHECK(has(load_error(f), "quad 3 differs from the reserved ROM quad"));
}

TEST_CASE("RAM pointer in a file", "[loader][boot]") {
    auto f = elf::write_image(test::hello_image());
    poke_word(f, 20, Y, Word::ram(0x10));
    CHECK(has(load_error(f), "quad 20 field Y is a RAM pointer"));
}

TEST_CASE("pointer past the segment", "[loader][boot]") {
    auto f = elf::write_image(test::hello_image());
    poke_word(f, 44, Z, Word::rom(45));
    CHECK(has(load_error(f), "quad 44 field Z points past the segment"));
}

TEST_CASE("entry is not an instruction", "[loader][boot]") {
    auto f = elf::write_image(test::hello_image());
    poke_word(f, 16, T, PAIR_T);
    CHECK(has(load_error(f), "quad 16, the entry, is not an instruction"));
}

TEST_CASE("hello world", "[loader][boot]") {
    Run r;
    REQUIRE(r.loader.load_image(elf::write_image(test::hello_image())));
    CHECK(r.m.rom_size() == 45);
    CHECK(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.out.str() == "#hello\n");
    CHECK(r.audits.empty());
}

TEST_CASE("missing capability aborts with #pattern,^0017", "[loader][boot]") {
    Run r;
    REQUIRE(r.loader.load_image(elf::write_image(test::hello_image(false))));
    CHECK(r.m.run_loop(0) == fix(E_OK));
    CHECK(r.out.str().empty());
    REQUIRE(r.audits.size() == 1);
    CHECK(r.audits[0].error == E_ABORT);
    CHECK(r.audits[0].reason == Word::rom(test::HELLO_REASON));
    CHECK(r.reasons[0] == "(#pattern . ^0017)");
}

TEST_CASE("grant-all gives every installed device", "[loader][boot]") {
    std::ostringstream out;
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>(out));
    Loader loader{m, LoadOptions{.grant_all = true}};
    REQUIRE(loader.load_image(elf::write_image(test::hello_image(false))));
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n");
}

TEST_CASE("only the listed devices are granted", "[loader][boot]") {
    Machine m;
    for (std::int64_t k = 0; k <= 5; ++k) {
        m.install_device(k, std::make_unique<devices::DebugDevice>());
    }
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 1};
    Loader loader{m};
    REQUIRE(loader.load_image(elf::write_image(spec)));
    const Word dict = m.event_message(m.e_first());
    std::vector<Word> keys;
    for (Word d = dict; m.typeq(DICT_T, d); d = m.z(d))
        keys.push_back(m.x(d));
    CHECK(keys == std::vector<Word>{fix(0), fix(1)});
}

TEST_CASE("a key listed twice is granted once", "[loader][boot]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 0};
    Loader loader{m};
    REQUIRE(loader.load_image(elf::write_image(spec)));
    const Word dict = m.event_message(m.e_first());
    REQUIRE(m.typeq(DICT_T, dict));
    CHECK(m.z(dict) == NIL);
}

TEST_CASE("a dynamic device is granted as a proxy of the host device", "[loader][boot]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    devices::HostDevice& host = install_host(m);
    CHECK(m.has_device(devices::FS_KEY));
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 103};
    Loader loader{m};
    REQUIRE(loader.load_image(elf::write_image(spec)));
    const auto e = entries(m, m.event_message(m.e_first()));
    REQUIRE(e.size() == 2);
    CHECK(e[0] == std::pair{fix(0), device_cap(0)});
    CHECK(e[1].first == fix(103));
    REQUIRE(e[1].second.is_cap());
    CHECK(m.get(Machine::cap_to_ptr(e[1].second))[T] == PROXY_T);
    CHECK(m.get(Machine::cap_to_ptr(e[1].second))[X] == device_cap(devices::HOST_KEY));
    CHECK(host.live_proxies() == 1);
    CHECK(m.run_loop(0) == fix(E_OK));
}

TEST_CASE("a dynamic device that is not served fails the load", "[loader][boot]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 103};
    Loader loader{m};
    const auto r = loader.load_image(elf::write_image(spec));
    REQUIRE_FALSE(r);
    CHECK(has(r.error().to_string(), "the image needs device 103, which is not installed"));
    CHECK(m.rom_size() == ROM_BASE_OFS);
}

TEST_CASE("grant-all gives the served dynamic devices too", "[loader][boot]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    install_host(m);
    CHECK(m.device_keys() == std::vector<std::int64_t>{0, 11, 103});
    Loader loader{m, LoadOptions{.grant_all = true}};
    REQUIRE(loader.load_image(elf::write_image(test::hello_image(false))));
    const auto e = entries(m, m.event_message(m.e_first()));
    REQUIRE(e.size() == 3);
    CHECK(e[0].first == fix(0));
    CHECK(e[1] == std::pair{fix(11), device_cap(11)});
    CHECK(e[2].first == fix(103));
    CHECK(m.get(Machine::cap_to_ptr(e[2].second))[X] == device_cap(devices::HOST_KEY));
}

TEST_CASE("an image without a devices note gets no devices", "[loader][boot]") {
    Machine m;
    m.install_device(0, std::make_unique<devices::DebugDevice>());
    auto spec = test::hello_image();
    spec.devices.reset();
    Loader loader{m};
    REQUIRE(loader.load_image(elf::write_image(spec)));
    CHECK(m.event_message(m.e_first()) == NIL);
}

TEST_CASE("a second image is rejected", "[loader][boot]") {
    Run r;
    const auto f = elf::write_image(test::hello_image());
    REQUIRE(r.loader.load_image(f));
    const auto rom_before = r.m.rom_size();
    const auto again = r.loader.load_image(f);
    REQUIRE_FALSE(again);
    CHECK(has(again.error().to_string(), "already holds an image"));
    CHECK(r.m.rom_size() == rom_before);
    Loader other{r.m};
    CHECK_FALSE(other.load_image(f));
}

TEST_CASE("the load map finds the image's symbol", "[loader][boot]") {
    Run r;
    REQUIRE(r.loader.load_image(elf::write_image(test::hello_image())));
    const LoadedFile* f = r.loader.file_at(Word::rom(test::HELLO_SITE));
    REQUIRE(f != nullptr);
    const auto hit = f->symbols.nearest(test::HELLO_SITE * 32);
    REQUIRE(hit);
    CHECK(hit->name == "examples.hello::boot");
    CHECK(hit->offset == 0xc0);
}
