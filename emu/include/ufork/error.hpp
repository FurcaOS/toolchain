// The error codes of a uFork machine (uFork lib.rs).
#pragma once

#include <cstdint>
#include <string_view>

namespace ufork {

using Error = std::int32_t;

inline constexpr Error E_OK = 0;         // not an error
inline constexpr Error E_FAIL = -1;      // general failure
inline constexpr Error E_BOUNDS = -2;    // out of bounds
inline constexpr Error E_NO_MEM = -3;    // no memory available
inline constexpr Error E_NOT_FIX = -4;   // fixnum required
inline constexpr Error E_NOT_CAP = -5;   // capability required
inline constexpr Error E_NOT_PTR = -6;   // memory pointer required
inline constexpr Error E_NOT_ROM = -7;   // ROM pointer required
inline constexpr Error E_NOT_RAM = -8;   // RAM pointer required
inline constexpr Error E_NOT_EXE = -9;   // instruction required
inline constexpr Error E_NO_TYPE = -10;  // type required
inline constexpr Error E_MEM_LIM = -11;  // sponsor memory limit reached
inline constexpr Error E_CPU_LIM = -12;  // sponsor instruction limit reached
inline constexpr Error E_MSG_LIM = -13;  // sponsor event limit reached
inline constexpr Error E_ASSERT = -14;   // assertion failed
inline constexpr Error E_STOP = -15;     // actor transaction stopped
inline constexpr Error E_ABORT = -16;    // actor transaction aborted

// The name of an error code, as lib.rs spells it; "E_?" for others.
[[nodiscard]] constexpr std::string_view error_name(Error e) noexcept {
    switch (e) {
        case E_OK:
            return "E_OK";
        case E_FAIL:
            return "E_FAIL";
        case E_BOUNDS:
            return "E_BOUNDS";
        case E_NO_MEM:
            return "E_NO_MEM";
        case E_NOT_FIX:
            return "E_NOT_FIX";
        case E_NOT_CAP:
            return "E_NOT_CAP";
        case E_NOT_PTR:
            return "E_NOT_PTR";
        case E_NOT_ROM:
            return "E_NOT_ROM";
        case E_NOT_RAM:
            return "E_NOT_RAM";
        case E_NOT_EXE:
            return "E_NOT_EXE";
        case E_NO_TYPE:
            return "E_NO_TYPE";
        case E_MEM_LIM:
            return "E_MEM_LIM";
        case E_CPU_LIM:
            return "E_CPU_LIM";
        case E_MSG_LIM:
            return "E_MSG_LIM";
        case E_ASSERT:
            return "E_ASSERT";
        case E_STOP:
            return "E_STOP";
        case E_ABORT:
            return "E_ABORT";
        default:
            return "E_?";
    }
}

}  // namespace ufork
