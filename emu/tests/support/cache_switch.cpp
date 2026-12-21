// Runs a test executable with the decoded-instruction cache off when the
// environment says FURCA_DECODED_CACHE=0: ctest registers the instruction
// tests once each way.
#include <catch2/reporters/catch_reporter_event_listener.hpp>
#include <catch2/reporters/catch_reporter_registrars.hpp>

#include <cstdlib>
#include <string_view>

#include "ufork/core/config.hpp"

namespace {

class CacheSwitch : public Catch::EventListenerBase {
public:
    using Catch::EventListenerBase::EventListenerBase;
    void testRunStarting(const Catch::TestRunInfo&) override {
        const char* v = std::getenv("FURCA_DECODED_CACHE");
        ufork::decoded_cache_default = v == nullptr || std::string_view{v} != "0";
    }
};

}  // namespace

CATCH_REGISTER_LISTENER(CacheSwitch)
