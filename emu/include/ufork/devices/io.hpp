// The I/O device, key 3 (uFork io_dev.md, wasm io_dev.rs): a requestor
// `to_cancel,callback,input`. The input #? reads a code point from standard
// input and produces it; a fixnum writes it as a code point to standard
// output and produces #?. Results are `#t,value`. Input is decoded as UTF-8.
//
// Standard input is read without blocking the run loop: a read that finds
// no input waits, and the device asks to be polled every millisecond. At
// the end of the input, a waiting read is never answered and the device no
// longer keeps the run loop waiting.
#pragma once

#include <cstdint>
#include <deque>
#include <iosfwd>
#include <memory>
#include <string>

#include "ufork/core/device.hpp"

namespace ufork::devices {

// Where the device reads its bytes from.
class Input {
public:
    enum class Read { data, none, end };
    Input() = default;
    virtual ~Input() = default;
    Input(const Input&) = delete;
    Input& operator=(const Input&) = delete;
    Input(Input&&) = delete;
    Input& operator=(Input&&) = delete;
    // Appends the bytes available now, without blocking.
    [[nodiscard]] virtual Read read_available(std::string& out) = 0;
};

// A file descriptor, read when select(2) reports it ready.
class FdInput final : public Input {
public:
    explicit FdInput(int fd) noexcept : fd_{fd} {}
    [[nodiscard]] Read read_available(std::string& out) override;

private:
    int fd_;
};

// Bytes given in advance: deterministic mode and tests.
class BufferInput final : public Input {
public:
    explicit BufferInput(std::string bytes) : bytes_{std::move(bytes)} {}
    [[nodiscard]] Read read_available(std::string& out) override;

private:
    std::string bytes_;
    bool given_ = false;
};

// All the bytes of a file descriptor, read until its end (deterministic mode).
[[nodiscard]] std::string read_all(int fd);

class IoDevice final : public Device {
public:
    IoDevice(std::unique_ptr<Input> in, std::ostream& out);

    Status handle_event(DeviceContext& ctx, const EventRef& event) override;
    [[nodiscard]] std::optional<Wakeup> pending() const override;
    void poll(DeviceContext& ctx) override;
    void roots(std::vector<Word>& out) const override;

    // The poll interval while a read waits for input.
    static constexpr std::uint64_t POLL_US = 1000;

private:
    void fill(DeviceContext& ctx);
    [[nodiscard]] Status answer(DeviceContext& ctx, Word event, Word value);

    std::unique_ptr<Input> in_;
    std::ostream& out_;
    std::string bytes_;      // read, not yet decoded
    std::deque<Num> chars_;  // decoded, not yet produced
    bool end_ = false;       // the input has ended
    Word waiting_ = UNDEF;   // the event of a waiting read
    std::uint64_t next_poll_ = 0;
};

}  // namespace ufork::devices
