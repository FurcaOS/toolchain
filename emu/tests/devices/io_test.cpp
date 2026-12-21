#include <catch2/catch_test_macros.hpp>

#include <sstream>

#include "support/echo.hpp"
#include "support/quad_builder.hpp"
#include "support/recorder.hpp"
#include "ufork/core/clock.hpp"
#include "ufork/core/printer.hpp"
#include "ufork/devices/io.hpp"
#include "ufork/devices/keys.hpp"

using namespace ufork;
using test::QuadBuilder;

namespace {

// Gives its chunks one per read, with `gaps` empty reads before each.
class StagedInput final : public devices::Input {
public:
    StagedInput(std::vector<std::string> chunks, int gaps)
        : chunks_{std::move(chunks)}, gaps_{gaps} {}
    Read read_available(std::string& out) override {
        if (next_ == chunks_.size()) return Read::end;
        if (skipped_ < gaps_) {
            ++skipped_;
            return Read::none;
        }
        skipped_ = 0;
        out += chunks_[next_++];
        return Read::data;
    }

private:
    std::vector<std::string> chunks_;
    int gaps_;
    int skipped_ = 0;
    std::size_t next_ = 0;
};

const Word IO = device_cap(devices::IO_KEY);

// Runs the echo actor on `in`; returns what it wrote.
std::string echo(std::unique_ptr<devices::Input> in) {
    Machine m;
    m.set_clock(std::make_unique<VirtualClock>(m));
    std::ostringstream out;
    m.install_device(devices::IO_KEY, std::make_unique<devices::IoDevice>(std::move(in), out));
    QuadBuilder b;
    test::echo_behavior(b);
    b.load(m);
    test::send(m, test::make_actor(m, b.at("echo"), IO), UNDEF);
    REQUIRE(m.run_loop(0) == fix(E_OK));
    CHECK(m.last_stop() == Stop::idle);
    return out.str();
}

}  // namespace

TEST_CASE("the echo program copies its input", "[devices][io]") {
    CHECK(echo(std::make_unique<devices::BufferInput>("abc")) == "abc");
}

TEST_CASE("input and output are UTF-8", "[devices][io]") {
    CHECK(echo(std::make_unique<devices::BufferInput>(
              "h\xC3\xA9llo \xE2\x82\xAC \xF0\x9F\x98\x80")) ==
          "h\xC3\xA9llo \xE2\x82\xAC \xF0\x9F\x98\x80");
    CHECK(echo(std::make_unique<devices::BufferInput>("a\xFF"
                                                      "b")) ==
          "a\xEF\xBF\xBD"
          "b");
}

TEST_CASE("a read waits for input that comes later", "[devices][io]") {
    // A sequence split across chunks is decoded once it is complete.
    auto in = std::make_unique<StagedInput>(std::vector<std::string>{"x\xC3", "\xA9y"}, 3);
    CHECK(echo(std::move(in)) == "x\xC3\xA9y");
}

TEST_CASE("empty input ends the run", "[devices][io]") {
    CHECK(echo(std::make_unique<devices::BufferInput>("")).empty());
}

TEST_CASE("a write produces #t,#? and a read #t,char", "[devices][io]") {
    Machine m;
    std::ostringstream out;
    m.install_device(devices::IO_KEY, std::make_unique<devices::IoDevice>(
                                          std::make_unique<devices::BufferInput>("Z"), out));
    auto rec = std::make_unique<test::Recorder>();
    test::Recorder& r = *rec;
    m.install_device(test::RECORDER_KEY, std::move(rec));
    const Word cb = device_cap(test::RECORDER_KEY);
    test::send(m, IO, test::list(m, {UNDEF, cb}, fix('!')));
    test::send(m, IO, test::list(m, {UNDEF, cb}, UNDEF));
    REQUIRE(m.run_loop(0) == fix(E_OK));
    REQUIRE(r.received.size() == 2);
    CHECK(format_value(m, r.received[0]) == "(#t . #?)");
    CHECK(format_value(m, r.received[1]) == "(#t . +90)");
    CHECK(out.str() == "!");
}

TEST_CASE("a second read while one waits is refused", "[devices][io]") {
    Machine m;
    m.set_clock(std::make_unique<VirtualClock>(m));
    std::ostringstream out;
    m.install_device(devices::IO_KEY,
                     std::make_unique<devices::IoDevice>(
                         std::make_unique<StagedInput>(std::vector<std::string>{"q"}, 5), out));
    auto rec = std::make_unique<test::Recorder>();
    test::Recorder& r = *rec;
    m.install_device(test::RECORDER_KEY, std::move(rec));
    std::vector<Error> errors;
    m.set_audit_fn([&](const Audit& a) { errors.push_back(a.error); });
    const Word cb = device_cap(test::RECORDER_KEY);
    test::send(m, IO, test::list(m, {UNDEF, cb}, UNDEF));
    test::send(m, IO, test::list(m, {UNDEF, cb}, UNDEF));
    REQUIRE(m.run_loop(0) == fix(E_OK));
    CHECK(errors == std::vector<Error>{E_FAIL});
    REQUIRE(r.received.size() == 1);
    CHECK(format_value(m, r.received[0]) == "(#t . +113)");
}
