// Runs a test executable with the JIT compiler when the environment says
// FURCA_JIT=1: every machine then compiles each entry point at its first
// execution, and native code checks the stack quads it follows.
#include <catch2/reporters/catch_reporter_event_listener.hpp>
#include <catch2/reporters/catch_reporter_registrars.hpp>

#include <cstdlib>
#include <string_view>

#include "support/jit_defaults.hpp"

namespace {

class JitSwitch : public Catch::EventListenerBase {
public:
    using Catch::EventListenerBase::EventListenerBase;
    void testRunStarting(const Catch::TestRunInfo&) override {
        const char* v = std::getenv("FURCA_JIT");
        if (v != nullptr && std::string_view{v} == "1") test::use_jit_everywhere();
    }
};

}  // namespace

CATCH_REGISTER_LISTENER(JitSwitch)
