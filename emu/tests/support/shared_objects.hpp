// Shared objects for the loader tests (addendum A), written to a directory
// of their own.
#pragma once

#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#include "ufork/elf/writer.hpp"
#include "ufork/word.hpp"

namespace test {

// `n` quads of `end commit`, which hold no pointers.
[[nodiscard]] inline std::vector<ufork::Quad> commits(std::size_t n) {
    using namespace ufork;
    return std::vector<Quad>(n, Quad{INSTR_T, fix(static_cast<Num>(Op::end)), fix(1), UNDEF});
}

[[nodiscard]] inline ufork::elf::DynamicSpec library(const std::string& soname, std::size_t quads,
                                                     std::vector<std::string> needed = {}) {
    ufork::elf::DynamicSpec s;
    s.rom = commits(quads);
    s.program = false;
    s.soname = soname;
    s.needed = std::move(needed);
    s.devices.reset();
    return s;
}

[[nodiscard]] inline ufork::elf::DynamicSpec program(std::size_t quads,
                                                     std::vector<std::string> needed = {}) {
    ufork::elf::DynamicSpec s;
    s.rom = commits(quads);
    s.program = true;
    s.needed = std::move(needed);
    s.devices = std::vector<std::int32_t>{};
    return s;
}

// A fresh directory for the files of one test.
[[nodiscard]] inline std::filesystem::path so_dir(const std::string& name) {
    const auto d =
        std::filesystem::temp_directory_path() / ("furca-so-" + std::to_string(::getpid())) / name;
    std::filesystem::remove_all(d);
    std::filesystem::create_directories(d);
    return d;
}

inline void put(const std::filesystem::path& path, const std::vector<std::byte>& bytes) {
    std::ofstream f(path, std::ios::binary);
    f.write(reinterpret_cast<const char*>(bytes.data()),
            static_cast<std::streamsize>(bytes.size()));
}

}  // namespace test
