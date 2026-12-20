#include <catch2/catch_test_macros.hpp>

#include "support/byte_buffer.hpp"
#include "ufork/elf/notes.hpp"

using namespace ufork;
using namespace ufork::elf;

namespace {

ProgramHeader segment_of(const test::ByteBuffer& b, std::uint64_t align = 4) {
    return ProgramHeader{.type = PT_NOTE,
                         .flags = PF_R,
                         .offset = 0,
                         .vaddr = 0,
                         .filesz = b.size(),
                         .memsz = b.size(),
                         .align = align};
}

}  // namespace

TEST_CASE("the notes of an image", "[elf][notes]") {
    test::ByteBuffer b;
    std::vector<std::byte> id(32, std::byte{0xAB});
    test::note(b, "GNU", NT_GNU_BUILD_ID, id);
    test::note(b, "Furca", NT_FURCA_TARGET, test::target_desc(3, 0, 0xFFFFFFFF));
    test::note(b, "Furca", NT_FURCA_DEVICES, test::devices_desc({0}));
    const auto n = read_notes(ByteReader{b.span()}, segment_of(b));
    REQUIRE(n.has_value());
    REQUIRE(n->build_id.has_value());
    CHECK(n->build_id->size() == 32);
    REQUIRE(n->target.has_value());
    CHECK(n->target->machine == MACHINE_OS);
    CHECK(n->target->profile == 0);
    CHECK(n->target->rom_capacity == 0xFFFFFFFF);
    REQUIRE(n->devices.has_value());
    CHECK(*n->devices == std::vector<std::int32_t>{0});
}

TEST_CASE("an empty devices note", "[elf][notes]") {
    test::ByteBuffer b;
    test::note(b, "Furca", NT_FURCA_DEVICES, {});
    const auto n = read_notes(ByteReader{b.span()}, segment_of(b));
    REQUIRE(n.has_value());
    REQUIRE(n->devices.has_value());
    CHECK(n->devices->empty());
    CHECK_FALSE(n->target.has_value());
}

TEST_CASE("a devices descriptor of 6 bytes", "[elf][notes]") {
    test::ByteBuffer b;
    const std::vector<std::byte> six(6, std::byte{0});
    test::note(b, "Furca", NT_FURCA_DEVICES, six);
    const auto n = read_notes(ByteReader{b.span()}, segment_of(b));
    REQUIRE_FALSE(n.has_value());
    CHECK(n.error().kind == LoadErrorKind::note);
    CHECK(n.error().message.find("devices note") != std::string::npos);
}

TEST_CASE("a target descriptor of the wrong size", "[elf][notes]") {
    test::ByteBuffer b;
    test::note(b, "Furca", NT_FURCA_TARGET, test::devices_desc({1}));
    CHECK_FALSE(read_notes(ByteReader{b.span()}, segment_of(b)).has_value());
}

TEST_CASE("notes of other owners are skipped", "[elf][notes]") {
    test::ByteBuffer b;
    test::note(b, "Other", NT_FURCA_TARGET, test::devices_desc({1}));
    test::note(b, "Furca", 99, test::devices_desc({1, 2, 3}));
    const auto n = read_notes(ByteReader{b.span()}, segment_of(b));
    REQUIRE(n.has_value());
    CHECK_FALSE(n->target.has_value());
    CHECK_FALSE(n->devices.has_value());
}

TEST_CASE("a note that overruns its segment", "[elf][notes]") {
    test::ByteBuffer b;
    test::note(b, "Furca", NT_FURCA_DEVICES, test::devices_desc({0, 1}));
    b.set_u32(4, 400);  // descsz
    const auto n = read_notes(ByteReader{b.span()}, segment_of(b));
    REQUIRE_FALSE(n.has_value());
    CHECK(n.error().offset == 0);
}
