#include "ufork/core/printer.hpp"

#include <array>
#include <cstdio>
#include <string_view>

namespace ufork {

namespace {

constexpr std::array<std::string_view, 16> ROM_LABELS{
    "#?",       "#nil",    "#f",     "#t",       "EMPTY_DQ", "#type_t", "#fixnum_t", "#sponsor_t",
    "#actor_t", "PROXY_T", "STUB_T", "#instr_t", "#pair_t",  "#dict_t", "FWD_REF_T", "FREE_T"};

constexpr int MAX_ITEMS = 64;  // a list is cut after this many items
constexpr int MAX_DEPTH = 8;   // nested lists below this depth print as (...)
constexpr std::size_t MAX_NAME = 256;

void append_utf8(std::string& out, std::uint32_t cp) {
    if (cp < 0x80) {
        out += static_cast<char>(cp);
    } else if (cp < 0x800) {
        out += static_cast<char>(0xC0 | (cp >> 6));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    } else if (cp < 0x10000) {
        out += static_cast<char>(0xE0 | (cp >> 12));
        out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (cp >> 18));
        out += static_cast<char>(0x80 | ((cp >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    }
}

void format(const Machine& m, Word w, int depth, std::string& out);

void format_list(const Machine& m, Word w, int depth, std::string& out) {
    if (depth >= MAX_DEPTH) {
        out += "(...)";
        return;
    }
    out += '(';
    int n = 0;
    for (; m.typeq(PAIR_T, w); w = m.cdr(w), ++n) {
        if (n == MAX_ITEMS) {
            out += " ...)";
            return;
        }
        if (n > 0) out += ' ';
        format(m, m.car(w), depth + 1, out);
    }
    if (w != NIL) {
        out += " . ";
        format(m, w, depth + 1, out);
    }
    out += ')';
}

void format(const Machine& m, Word w, int depth, std::string& out) {
    if (w.is_fix()) {
        const auto n = w.fix();
        if (n >= 0) out += '+';
        out += std::to_string(n);
        return;
    }
    if (w.is_rom() && w.ofs() < ROM_LABELS.size()) {
        out += ROM_LABELS[w.ofs()];
        return;
    }
    if (auto name = atom_name(m, w)) {
        out += '#';
        out += *name;
        return;
    }
    if (m.typeq(PAIR_T, w)) {
        format_list(m, w, depth, out);
        return;
    }
    out += format_address(w);
}

}  // namespace

std::string format_address(Word w) {
    std::array<char, 32> buf{};
    const char* prefix = w.is_cap() ? "@" : w.is_ram() ? "^r" : w.is_rom() ? "^" : "?";
    if (!w.is_ptr() && !w.is_cap()) {
        std::snprintf(buf.data(), buf.size(), "?%016llx", static_cast<unsigned long long>(w.raw));
        return buf.data();
    }
    std::snprintf(buf.data(), buf.size(), "%s%04llx", prefix,
                  static_cast<unsigned long long>(w.ofs()));
    return buf.data();
}

std::optional<std::string> atom_name(const Machine& m, Word w) {
    if (!w.is_ptr()) return std::nullopt;
    const Quad atom = m.get(w);
    if (!atom[T].is_ptr() || atom[T].ofs() < ROM_LABELS.size()) return std::nullopt;
    const Quad type = m.get(atom[T]);
    if (type[T] != TYPE_T || type[X] != fix(1) || !m.typeq(PAIR_T, atom[X])) return std::nullopt;
    std::string name;
    std::size_t n = 0;
    Word p = atom[X];
    for (; m.typeq(PAIR_T, p) && n < MAX_NAME; p = m.cdr(p), ++n) {
        const Word c = m.car(p);
        if (!c.is_fix() || c.fix() < 0 || c.fix() > 0x10FFFF) return std::nullopt;
        append_utf8(name, static_cast<std::uint32_t>(c.fix()));
    }
    if (p != NIL) return std::nullopt;
    return name;
}

std::string format_value(const Machine& m, Word w) {
    std::string out;
    format(m, w, 0, out);
    return out;
}

}  // namespace ufork
