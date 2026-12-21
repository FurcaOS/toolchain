// The keys of the core devices (emulator design §9.2).
#pragma once

#include <cstdint>

namespace ufork::devices {

inline constexpr std::int64_t DEBUG_KEY = 0;
inline constexpr std::int64_t CLOCK_KEY = 1;
inline constexpr std::int64_t TIMER_KEY = 2;
inline constexpr std::int64_t IO_KEY = 3;
inline constexpr std::int64_t BLOB_KEY = 4;
inline constexpr std::int64_t RANDOM_KEY = 5;
inline constexpr std::int64_t HOST_KEY = 11;  // not in this phase

}  // namespace ufork::devices
