#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/hello_image.hpp"
#include "support/quad_builder.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/devices/keys.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

// ROM with #:symbol_t at 16 and the atoms #hello at 17 and #héllo at 23.
void with_atoms(Machine& m) {
    std::vector<Quad> rom{Quad{TYPE_T, fix(1), UNDEF, UNDEF}};
    test::append_atom(rom, 17, "hello", Word::rom(16));
    rom.push_back(Quad{Word::rom(16), Word::rom(24), UNDEF, UNDEF});
    const std::u32string name = U"héllo";
    for (std::size_t i = 0; i < name.size(); ++i) {
        const Word next = i + 1 < name.size() ? Word::rom(25 + i) : NIL;
        rom.push_back(Quad{PAIR_T, fix(static_cast<Num>(name[i])), next, UNDEF});
    }
    REQUIRE(m.rom_write(16, rom) == E_OK);
}

}  // namespace

TEST_CASE("values print in assembler notation", "[devices][printer]") {
    Machine m;
    with_atoms(m);
    CHECK(format_value(m, fix(42)) == "+42");
    CHECK(format_value(m, fix(0)) == "+0");
    CHECK(format_value(m, fix(-3)) == "-3");
    CHECK(format_value(m, UNDEF) == "#?");
    CHECK(format_value(m, NIL) == "#nil");
    CHECK(format_value(m, TRUE) == "#t");
    CHECK(format_value(m, FALSE) == "#f");
    CHECK(format_value(m, PAIR_T) == "#pair_t");
    CHECK(format_value(m, Word::rom(17)) == "#hello");
    CHECK(format_value(m, Word::rom(23)) == "#h\xC3\xA9llo");
    CHECK(format_value(m, Word::rom(16)) == "^0010");  // the type itself
    CHECK(format_value(m, Word::ram(0x20)) == "^r0020");
    CHECK(format_value(m, Word::cap(0x20)) == "@0020");
    const Word improper = m.reserve(Quad{PAIR_T, Word::rom(17), Word::rom(16), UNDEF}).value();
    CHECK(format_value(m, improper) == "(#hello . ^0010)");
}

TEST_CASE("lists print in parentheses, cyclic ones cut", "[devices][printer]") {
    Machine m;
    const Word inner = test::list(m, {fix(2)});
    CHECK(format_value(m, test::list(m, {fix(1), inner, fix(3)})) == "(+1 (+2) +3)");
    const Word cycle = test::list(m, {fix(1)});
    m.set_y(cycle, cycle);
    CHECK(format_value(m, cycle).ends_with("+1 +1 ...)"));
}

TEST_CASE("the debug device prints #hello and (+1 +2 +3)", "[devices][debug]") {
    Machine m;
    with_atoms(m);
    std::ostringstream out;
    m.install_device(devices::DEBUG_KEY, std::make_unique<devices::DebugDevice>(out));
    QuadBuilder b{40};
    b.label("beh").push(Word::rom(17)).push(device_cap(devices::DEBUG_KEY));
    b.op(Op::actor, ActorOp::send);
    b.push(NIL).push(fix(3)).push(fix(2)).push(fix(1)).op(Op::pair, fix(3));
    b.push(device_cap(devices::DEBUG_KEY)).op(Op::actor, ActorOp::send).end_commit();
    b.load(m);
    test::send(m, test::make_actor(m, b.at("beh")), NIL);
    CHECK(m.run_loop(0) == fix(E_OK));
    CHECK(out.str() == "#hello\n(+1 +2 +3)\n");
}
