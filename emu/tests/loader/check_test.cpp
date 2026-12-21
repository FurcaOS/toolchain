#include <catch2/catch_test_macros.hpp>

#include <cstring>

#include "support/hello_image.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/loader/loader.hpp"

using namespace ufork;

namespace {

constexpr std::size_t E_ENTRY = 24;
constexpr std::size_t PHOFF = 64;
constexpr std::size_t PHENT = 56;
// Fields of a program header.
constexpr std::size_t P_TYPE = 0;
constexpr std::size_t P_FLAGS = 4;
constexpr std::size_t P_VADDR = 16;
constexpr std::size_t P_FILESZ = 32;
constexpr std::size_t P_MEMSZ = 40;

template <typename T>
void poke(std::vector<std::byte>& f, std::size_t at, T v) {
    std::memcpy(f.data() + at, &v, sizeof v);  // the hosts are little-endian
}

struct Fixture {
    Machine m;
    Fixture() { m.install_device(0, std::make_unique<devices::DebugDevice>()); }
    explicit Fixture(const Config& c) : m{c} {
        m.install_device(0, std::make_unique<devices::DebugDevice>());
    }
};

std::string error_of(const Machine& m, const std::vector<std::byte>& f) {
    const auto r = check_image(m, f);
    REQUIRE_FALSE(r);
    return r.error().to_string();
}

bool has(const std::string& s, const std::string& part) {
    return s.find(part) != std::string::npos;
}

}  // namespace

TEST_CASE("the hello image passes the checks", "[loader][check]") {
    Fixture fx;
    const auto r = check_image(fx.m, elf::write_image(test::hello_image()));
    REQUIRE(r);
    CHECK(r->quads == 45);
    CHECK(r->load.offset == 0xc0);
}

TEST_CASE("wrong entry", "[loader][check]") {
    Fixture fx;
    auto f = elf::write_image(test::hello_image());
    poke<std::uint64_t>(f, E_ENTRY, 0x100);
    CHECK(has(error_of(fx.m, f), "e_entry is 0x100"));
}

TEST_CASE("second loadable segment", "[loader][check]") {
    Fixture fx;
    auto f = elf::write_image(test::hello_image());
    poke<std::uint32_t>(f, PHOFF + PHENT + P_TYPE, elf::PT_LOAD);
    CHECK(has(error_of(fx.m, f), "segment 1 is a second PT_LOAD segment"));
}

TEST_CASE("partial quad", "[loader][check]") {
    Fixture fx;
    auto f = elf::write_image(test::hello_image());
    poke<std::uint64_t>(f, PHOFF + P_FILESZ, 0x5a8);
    poke<std::uint64_t>(f, PHOFF + P_MEMSZ, 0x5a8);
    CHECK(has(error_of(fx.m, f), "not a multiple of 32"));
}

TEST_CASE("segment shape", "[loader][check]") {
    Fixture fx;
    {
        auto f = elf::write_image(test::hello_image());
        poke<std::uint32_t>(f, PHOFF + P_FLAGS, elf::PF_R);
        CHECK(has(error_of(fx.m, f), "PF_X"));
    }
    {
        auto f = elf::write_image(test::hello_image());
        poke<std::uint64_t>(f, PHOFF + P_VADDR, 0x1000);
        CHECK(has(error_of(fx.m, f), "is at 0x1000"));
    }
    {
        auto f = elf::write_image(test::hello_image());
        poke<std::uint64_t>(f, PHOFF + P_MEMSZ, 0x5c0);
        CHECK(has(error_of(fx.m, f), "p_memsz"));
    }
    {
        auto f = elf::write_image(test::hello_image());
        poke<std::uint32_t>(f, PHOFF + PHENT + P_TYPE, elf::PT_NULL);
        CHECK(has(error_of(fx.m, f), "no PT_NOTE"));
    }
}

TEST_CASE("image for another machine", "[loader][check]") {
    Fixture fx;
    auto spec = test::hello_image();
    spec.target.machine = 1;
    CHECK(has(error_of(fx.m, elf::write_image(spec)), "machine 1"));
}

TEST_CASE("ROM capacity and size", "[loader][check]") {
    Config c;
    c.rom_max = 40;
    Fixture fx{c};
    CHECK(has(error_of(fx.m, elf::write_image(test::hello_image())),
              "the segment has 45 quads; the configured ROM has 40"));
    auto spec = test::hello_image();
    spec.target.rom_capacity = 1000;
    CHECK(has(error_of(fx.m, elf::write_image(spec)), "linked for a ROM of 1000 quads"));
}

TEST_CASE("devices must be installed", "[loader][check]") {
    Machine bare;
    CHECK(has(error_of(bare, elf::write_image(test::hello_image())), "needs device 0"));
    Fixture fx;
    auto spec = test::hello_image();
    spec.devices = std::vector<std::int32_t>{0, 11};
    CHECK(has(error_of(fx.m, elf::write_image(spec)), "needs device 11"));
}

TEST_CASE("objects and shared objects are not images", "[loader][check]") {
    Fixture fx;
    auto f = elf::write_image(test::hello_image());
    poke<std::uint16_t>(f, 16, elf::ET_DYN);
    CHECK(has(error_of(fx.m, f), "ET_EXEC"));
}
