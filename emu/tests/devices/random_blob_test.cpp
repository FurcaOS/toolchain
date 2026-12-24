#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <sstream>
#include <string>

#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/devices/blob.hpp"
#include "ufork/devices/debug.hpp"
#include "ufork/devices/keys.hpp"
#include "ufork/devices/random.hpp"

using namespace ufork;
using test::QuadBuilder;
using test::Recorder;

namespace {

const Word RANDOM = device_cap(devices::RANDOM_KEY);
const Word BLOB = device_cap(devices::BLOB_KEY);
const Word REC = device_cap(test::RECORDER_KEY);

struct Rig {
    Machine m;
    Recorder* rec = nullptr;
    devices::BlobDevice* blob = nullptr;
    std::vector<Error> errors;

    explicit Rig(std::uint64_t seed = 7, std::size_t blob_max = 1024) {
        m.install_device(devices::RANDOM_KEY, std::make_unique<devices::RandomDevice>(
                                                  std::make_unique<devices::SeededRandom>(seed)));
        auto b = std::make_unique<devices::BlobDevice>(blob_max);
        blob = b.get();
        m.install_device(devices::BLOB_KEY, std::move(b));
        auto r = std::make_unique<Recorder>();
        rec = r.get();
        m.install_device(test::RECORDER_KEY, std::move(r));
        m.set_audit_fn([this](const Audit& a) { errors.push_back(a.error); });
    }
    // Sends `msg` to `target` and runs until idle; returns what the recorder
    // got. It keeps what it got before, as roots.
    std::vector<Word> ask(Word target, Word msg) {
        const std::size_t before = rec->received.size();
        test::send(m, target, msg);
        REQUIRE(m.run_loop(0) == fix(E_OK));
        return {rec->received.begin() + static_cast<std::ptrdiff_t>(before), rec->received.end()};
    }
    Word ask1(Word target, Word msg) {
        const auto v = ask(target, msg);
        REQUIRE(v.size() == 1);
        return v[0];
    }
};

std::vector<Num> ten_randoms(std::uint64_t seed) {
    Rig r{seed};
    std::vector<Num> out;
    for (int i = 0; i < 10; ++i)
        out.push_back(r.ask1(RANDOM, REC).fix());
    return out;
}

}  // namespace

TEST_CASE("random values stay in range", "[devices][random]") {
    Rig r;
    for (int i = 0; i < 200; ++i) {
        const Num v = r.ask1(RANDOM, test::list(r.m, {REC}, fix(6))).fix();
        CHECK((v >= 0 && v <= 6));
        const Num w = r.ask1(RANDOM, test::list(r.m, {REC}, fix(-5))).fix();
        CHECK((w >= -5 && w <= 0));
        const Num x = r.ask1(RANDOM, test::list(r.m, {REC, fix(3)}, fix(-3))).fix();
        CHECK((x >= -3 && x <= 3));
    }
    CHECK(r.ask1(RANDOM, test::list(r.m, {REC}, fix(0))) == fix(0));
    CHECK(r.ask1(RANDOM, REC).is_fix());
    CHECK(r.ask(RANDOM, test::list(r.m, {REC, TRUE}, fix(3))).empty());
    CHECK(r.errors == std::vector<Error>{E_NOT_FIX});
}

TEST_CASE("the full fixnum range is covered without overflow", "[devices][random]") {
    devices::SeededRandom s{1};
    for (int i = 0; i < 100; ++i) {
        const Num v = devices::uniform(s, FIX_MIN, FIX_MAX);
        CHECK((v >= FIX_MIN && v <= FIX_MAX));
    }
}

TEST_CASE("a seed gives the same sequence", "[devices][random]") {
    CHECK(ten_randoms(7) == ten_randoms(7));
    CHECK(ten_randoms(7) != ten_randoms(8));
}

TEST_CASE("a blob round trip", "[devices][blob]") {
    Rig r;
    const Word blob = r.ask1(BLOB, test::list(r.m, {REC}, fix(4)));
    REQUIRE(blob.is_cap());
    CHECK(r.blob->live() == 1);
    CHECK(r.ask1(blob, REC) == fix(4));                                       // size
    CHECK(r.ask1(blob, test::list(r.m, {REC, fix(2)}, fix(7))) == TRUE);      // write
    CHECK(r.ask1(blob, test::list(r.m, {REC}, fix(2))) == fix(7));            // read
    CHECK(r.ask1(blob, test::list(r.m, {REC}, fix(0))) == fix(0));            // zeroed
    CHECK(r.ask1(blob, test::list(r.m, {REC}, fix(4))) == UNDEF);             // out of bounds
    CHECK(r.ask1(blob, test::list(r.m, {REC, fix(9)}, fix(1))) == FALSE);     // out of bounds
    CHECK(r.ask1(blob, test::list(r.m, {REC, fix(0)}, NIL)) == UNDEF);        // bad value
    CHECK(r.ask1(blob, test::list(r.m, {REC, fix(1)}, fix(0x1FF))) == TRUE);  // a byte
    CHECK(r.ask1(blob, test::list(r.m, {REC}, fix(1))) == fix(0xFF));
    const Word src = r.ask1(blob, test::list(r.m, {fix(1), fix(10)}, REC));  // source
    CHECK(format_value(r.m, src) == "(+1 +3 . " + format_value(r.m, blob) + ")");
    // Nothing is left at the end and behind it.
    for (const int offset : {4, 9}) {
        const Word end = r.ask1(blob, test::list(r.m, {fix(offset), fix(10)}, REC));
        CHECK(format_value(r.m, end) ==
              "(+" + std::to_string(offset) + " +0 . " + format_value(r.m, blob) + ")");
    }
}

TEST_CASE("an allocation beyond the cap produces #?", "[devices][blob]") {
    Rig r{7, 8};
    CHECK(r.ask1(BLOB, test::list(r.m, {REC}, fix(9))) == UNDEF);
    CHECK(r.ask1(BLOB, test::list(r.m, {REC}, fix(-1))) == UNDEF);
    CHECK(r.ask1(BLOB, test::list(r.m, {REC}, fix(8))).is_cap());
    CHECK(r.ask1(BLOB, test::list(r.m, {REC}, fix(1))) == UNDEF);
}

TEST_CASE("a blob is released when its proxy is collected", "[devices][blob]") {
    Rig r;
    const Word blob = r.ask1(BLOB, test::list(r.m, {REC}, fix(100)));
    REQUIRE(blob.is_cap());
    r.m.gc_collect();
    CHECK(r.blob->live() == 1);  // the recorder still holds it
    r.rec->received.clear();
    r.m.gc_collect();
    CHECK(r.blob->live() == 0);
    CHECK(r.blob->bytes() == 0);
}

// core.rs device_operations: a blob of 13 for an actor that hands it to the
// debug device, a blob of 3 straight to the debug device, and a count to 7.
TEST_CASE("ported: device_operations", "[devices][blob][rust]") {
    Machine m;
    std::ostringstream out;
    m.install_device(devices::DEBUG_KEY, std::make_unique<devices::DebugDevice>(out));
    auto blob_dev = std::make_unique<devices::BlobDevice>();
    devices::BlobDevice& blobs = *blob_dev;
    m.install_device(devices::BLOB_KEY, std::move(blob_dev));
    std::vector<Audit> audits;
    m.set_audit_fn([&](const Audit& a) { audits.push_back(a); });
    const Word DEBUG = device_cap(devices::DEBUG_KEY);
    const Word send = fix(static_cast<Num>(ActorOp::send));
    QuadBuilder b;
    b.label("commit").end_commit();
    b.label("send_msg").op_to(Op::actor, send, "commit");
    b.label("t_dev").push(fix(7)).push("count_to").op(Op::actor, ActorOp::become);
    b.push(fix(5)).op(Op::actor, ActorOp::self).op(Op::actor, ActorOp::send);
    b.push(fix(13)).push(UNDEF).push("blob_io").op(Op::actor, ActorOp::create);
    b.op(Op::pair, fix(1)).push(BLOB).op(Op::actor, ActorOp::send);
    b.push(fix(3)).push(DEBUG).op(Op::pair, fix(1)).op_to(Op::push, BLOB, "send_msg");
    b.label("blob_io").op(Op::msg, fix(0)).op_to(Op::push, DEBUG, "send_msg");
    b.label("count_to").op(Op::msg, fix(0)).op(Op::state, fix(0)).op(Op::cmp, CmpOp::lt);
    b.op_to(Op::if_, "count_to.next", "commit");
    b.label("count_to.next").op(Op::msg, fix(0)).push(fix(1)).op(Op::alu, AluOp::add);
    b.op(Op::actor, ActorOp::self).op(Op::actor, ActorOp::send).op_to(Op::dup, fix(0), "commit");
    b.load(m);
    test::send(m, test::make_actor(m, b.at("t_dev")), NIL);
    CHECK(m.run_loop(1024) == fix(E_OK));
    CHECK(audits.empty());
    // Both proxies reached the debug device; nothing holds them now.
    const std::string printed = out.str();
    CHECK(std::count(printed.begin(), printed.end(), '\n') == 2);
    CHECK(printed.starts_with("@"));
    CHECK(blobs.live() == 0);  // released by the collection before idle
}
