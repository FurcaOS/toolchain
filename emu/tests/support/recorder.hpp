// A test device that records the messages it receives, and keeps them
// alive as collector roots.
#pragma once

#include <vector>

#include "ufork/core/device.hpp"

namespace test {

class Recorder final : public ufork::Device {
public:
    std::vector<ufork::Word> received;
    ufork::Status handle_event(ufork::DeviceContext&, const ufork::EventRef& e) override {
        received.push_back(e.message);
        return {};
    }
    void roots(std::vector<ufork::Word>& out) const override {
        out.insert(out.end(), received.begin(), received.end());
    }
};

// The key at which tests install a Recorder.
inline constexpr std::int64_t RECORDER_KEY = 7;

}  // namespace test
