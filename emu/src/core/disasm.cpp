#include "ufork/core/disasm.hpp"

#include <array>
#include <string_view>

#include "ufork/core/instr.hpp"
#include "ufork/core/printer.hpp"

namespace ufork {

namespace {

std::string_view op_name(Op op) noexcept {
    switch (op) {
        case Op::debug:
            return "debug";
        case Op::jump:
            return "jump";
        case Op::push:
            return "push";
        case Op::if_:
            return "if";
        case Op::typeq:
            return "typeq";
        case Op::eq:
            return "eq";
        case Op::assert_:
            return "assert";
        case Op::sponsor:
            return "sponsor";
        case Op::actor:
            return "actor";
        case Op::dict:
            return "dict";
        case Op::deque:
            return "deque";
        case Op::alu:
            return "alu";
        case Op::cmp:
            return "cmp";
        case Op::end:
            return "end";
        case Op::quad:
            return "quad";
        case Op::pair:
            return "pair";
        case Op::part:
            return "part";
        case Op::nth:
            return "nth";
        case Op::pick:
            return "pick";
        case Op::roll:
            return "roll";
        case Op::dup:
            return "dup";
        case Op::drop:
            return "drop";
        case Op::msg:
            return "msg";
        case Op::state:
            return "state";
    }
    return "?";
}

// The qualifier names of a qualified op-code, indexed from `first`.
struct Qualifiers {
    Num first;
    std::span<const std::string_view> names;
};

constexpr std::array<std::string_view, 7> SPONSOR_Q{"new",     "memory", "events", "cycles",
                                                    "reclaim", "start",  "stop"};
constexpr std::array<std::string_view, 5> ACTOR_Q{"send", "post", "create", "become", "self"};
constexpr std::array<std::string_view, 5> DICT_Q{"has", "get", "add", "set", "del"};
constexpr std::array<std::string_view, 7> DEQUE_Q{"new", "empty", "push", "pop",
                                                  "put", "pull",  "len"};
constexpr std::array<std::string_view, 13> ALU_Q{"not", "and", "or",  "xor", "add", "sub", "mul",
                                                 "div", "lsl", "lsr", "asr", "rol", "ror"};
constexpr std::array<std::string_view, 6> CMP_Q{"eq", "ge", "gt", "lt", "le", "ne"};
constexpr std::array<std::string_view, 3> END_Q{"abort", "stop", "commit"};

std::optional<Qualifiers> qualifiers(Op op) noexcept {
    switch (op) {
        case Op::sponsor:
            return Qualifiers{0, SPONSOR_Q};
        case Op::actor:
            return Qualifiers{0, ACTOR_Q};
        case Op::dict:
            return Qualifiers{0, DICT_Q};
        case Op::deque:
            return Qualifiers{0, DEQUE_Q};
        case Op::alu:
            return Qualifiers{0, ALU_Q};
        case Op::cmp:
            return Qualifiers{0, CMP_Q};
        case Op::end:
            return Qualifiers{-1, END_Q};
        default:
            return std::nullopt;
    }
}

// Op-codes whose operand is a count or an index, written as a plain number.
bool counted(Op op) noexcept {
    switch (op) {
        case Op::quad:
        case Op::pair:
        case Op::part:
        case Op::nth:
        case Op::pick:
        case Op::roll:
        case Op::dup:
        case Op::drop:
        case Op::msg:
        case Op::state:
            return true;
        default:
            return false;
    }
}

std::string operand(const Machine& m, const Instr& in) {
    if (const auto q = qualifiers(in.op)) {
        if (in.imm.is_fix()) {
            const Num i = in.imm.fix() - q->first;
            if (i >= 0 && static_cast<std::size_t>(i) < q->names.size()) {
                return std::string(q->names[static_cast<std::size_t>(i)]);
            }
        }
        return format_value(m, in.imm);
    }
    if (counted(in.op) && in.imm.is_fix()) return std::to_string(in.imm.fix());
    switch (in.op) {
        case Op::debug:
        case Op::jump:
            return {};
        case Op::if_:
            return format_address(in.imm);
        default:
            return format_value(m, in.imm);
    }
}

}  // namespace

std::string disassemble(const Machine& m, Word ip) {
    if (!ip.is_ptr()) return "<not an instruction>";
    const auto in = decode(m.get(ip));
    if (!in) return in.error() == E_NOT_EXE ? "<not an instruction>" : "<illegal op>";
    std::string text(op_name(in->op));
    if (const std::string arg = operand(m, *in); !arg.empty()) text += ' ' + arg;
    return text;
}

std::string format_stack(const Machine& m, Word sp, int max) {
    if (!m.typeq(PAIR_T, sp)) return "empty";
    std::string text;
    for (int n = 0; m.typeq(PAIR_T, sp); ++n, sp = m.cdr(sp)) {
        if (n == max) return text + " ...";
        if (n > 0) text += ' ';
        text += format_value(m, m.car(sp));
    }
    return text;
}

std::string trace_line(const Machine& m, Word ip, Word sp) {
    std::string line = format_address(ip) + "  " + disassemble(m, ip);
    if (line.size() < 28) line.resize(28, ' ');
    return line + "  stack: " + format_stack(m, sp);
}

}  // namespace ufork
