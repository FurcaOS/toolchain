// The decoded-instruction cache (emulator design §7.5).
#include <catch2/catch_test_macros.hpp>

#include <cstdlib>
#include <string_view>

#include "support/quad_builder.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

// An actor that pushes +1 and +2 and commits; returns its behavior.
Word load_commit(Machine& m) {
    QuadBuilder b;
    b.label("beh").push(fix(1)).push(fix(2)).end_commit();
    b.load(m);
    return b.at("beh");
}

}  // namespace

TEST_CASE("instructions are decoded on their first execution", "[core][cache]") {
    Config c;
    c.decoded_cache = true;
    c.jit = Jit::off;  // native code does not decode what it executes
    Machine m{c};
    const Word beh = load_commit(m);
    CHECK_FALSE(m.decoded_at(beh.ofs()));
    test::send(m, test::make_actor(m, beh), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    for (Raw q = beh.ofs(); q < beh.ofs() + 3; ++q)
        CHECK(m.decoded_at(q));
    CHECK_FALSE(m.decoded_at(beh.ofs() + 3));  // never executed
    // A second run uses the entries.
    test::send(m, test::make_actor(m, beh), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
}

TEST_CASE("without the cache nothing is kept", "[core][cache]") {
    Config c;
    c.decoded_cache = false;
    Machine m{c};
    const Word beh = load_commit(m);
    test::send(m, test::make_actor(m, beh), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK_FALSE(m.decoded_at(beh.ofs()));
}

TEST_CASE("clearing or writing ROM drops its decoded instructions", "[core][cache]") {
    Config c;
    c.decoded_cache = true;
    c.jit = Jit::off;  // native code does not decode what it executes
    Machine m{c};
    const Word beh = load_commit(m);
    test::send(m, test::make_actor(m, beh), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    REQUIRE(m.decoded_at(beh.ofs() + 1));
    const Quad first = m.rom()[beh.ofs()];
    REQUIRE(m.rom_write(beh.ofs(), std::span{&first, 1}) == E_OK);
    CHECK_FALSE(m.decoded_at(beh.ofs()));
    CHECK(m.decoded_at(beh.ofs() + 1));
    m.rom_clear(beh.ofs(), 3);
    CHECK_FALSE(m.decoded_at(beh.ofs() + 1));
    CHECK_FALSE(m.decoded_at(beh.ofs() + 2));
}

TEST_CASE("the test run sets the default of the cache", "[core][cache]") {
    const char* v = std::getenv("FURCA_DECODED_CACHE");
    CHECK(Config{}.decoded_cache == (v == nullptr || std::string_view{v} != "0"));
}
