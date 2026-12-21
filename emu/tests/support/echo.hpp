// An echo actor for the I/O device: its state is the device's capability.
// It reads a code point, writes it, and reads again.
#pragma once

#include "support/quad_builder.hpp"

namespace test {

// Appends the echo behavior at the builder's position, under `label`.
inline void echo_behavior(QuadBuilder& b, const std::string& label = "echo") {
    using namespace ufork;
    b.label(label).op(Op::msg, fix(-1)).op(Op::typeq, FIXNUM_T);  // a read result?
    b.op_to(Op::if_, label + ".write", label + ".read");
    b.label(label + ".read").push(UNDEF);  // input #?: read
    b.op(Op::actor, ActorOp::self).op(Op::pair, fix(1));
    b.push(UNDEF).op(Op::pair, fix(1));  // to_cancel #?
    b.op(Op::state, fix(0)).op(Op::actor, ActorOp::send).end_commit();
    b.label(label + ".write").op(Op::msg, fix(-1));  // input: the code point
    b.op(Op::actor, ActorOp::self).op(Op::pair, fix(1));
    b.push(UNDEF).op(Op::pair, fix(1));
    b.op(Op::state, fix(0)).op(Op::actor, ActorOp::send).end_commit();
}

}  // namespace test
