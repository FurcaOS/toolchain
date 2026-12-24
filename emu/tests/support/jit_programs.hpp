// Programs and configurations for the tests of native code.
#pragma once

#include <catch2/catch_test_macros.hpp>

#include <memory>

#include "support/differential.hpp"
#include "support/quad_builder.hpp"

namespace test {

inline Config small() {
    Config c;
    c.ram_init = 4096;
    c.jit_threshold = 1;
    c.jit_checked = true;
    c.jit_code_limit = 1 << 18;
    return c;
}

// Adds up the numbers from `rounds` to 1, with a list as garbage in every
// round, and commits.
inline QuadBuilder loop(Num rounds) {
    QuadBuilder b;
    b.label("beh").push(fix(0)).push(fix(rounds));
    b.label("loop")            // ( sum n )
        .op(Op::pick, fix(1))  // sum n n
        .op(Op::if_, "more")   // sum n
        .end_commit();
    b.label("more")
        .op(Op::roll, fix(2))     // n sum
        .op(Op::pick, fix(2))     // n sum n
        .op(Op::alu, AluOp::add)  // n sum'
        .push(NIL)
        .op(Op::pick, fix(2))
        .op(Op::pair, fix(1))  // n sum' (sum')
        .op(Op::drop, fix(1))
        .op(Op::roll, fix(2))  // sum' n
        .push(fix(1))
        .op(Op::alu, AluOp::sub)
        .push("loop")
        .op(Op::jump);
    return b;
}

inline void start(Machine& m, const QuadBuilder& b, int actors = 1) {
    b.load(m);
    for (int i = 0; i < actors; ++i)
        send(m, make_actor(m, b.at("beh")), NIL);
}

inline void same(const Config& c, const QuadBuilder& b, std::int64_t limit, std::int64_t slice = 0,
                 int actors = 1) {
    const Pair p = run_both(c, [&](Machine& m) { start(m, b, actors); }, limit, slice);
    INFO("limit " << limit << ", slice " << slice);
    if (p.difference) FAIL(*p.difference);
}

inline std::unique_ptr<Machine> machine(Config c) {
    c.jit = Jit::on;
    auto m = std::make_unique<Machine>(c);
    if (m->native_compiler() == nullptr) m->set_native_compiler(demand_compiler(c));
    return m;
}

}  // namespace test
