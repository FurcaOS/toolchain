cmake_minimum_required(VERSION 3.25)

project(furca_emu
    VERSION 0.1.0
    DESCRIPTION "Furca emulator: an interpreter for uFork ELF files with 64-bit words"
    LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

option(FURCA_EMU_WERROR "Treat warnings as errors" OFF)
option(FURCA_EMU_SANITIZE "Build with AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
option(FURCA_EMU_TESTS "Build the tests" ON)
option(FURCA_EMU_FUZZ "Build the libFuzzer targets (Clang only)" OFF)

# Compile options shared by every target of the project.
add_library(ufork_options INTERFACE)
target_compile_options(ufork_options INTERFACE -Wall -Wextra -Wpedantic)
if(FURCA_EMU_WERROR)
    target_compile_options(ufork_options INTERFACE -Werror)
endif()
if(FURCA_EMU_SANITIZE)
    target_compile_options(ufork_options INTERFACE
        -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer)
    target_link_options(ufork_options INTERFACE -fsanitize=address,undefined)
endif()
if(FURCA_EMU_FUZZ)
    # Coverage for libFuzzer in every library; the targets link the fuzzer.
    target_compile_options(ufork_options INTERFACE -fsanitize=fuzzer-no-link)
endif()

# Words and quads: header only.
add_library(ufork_word INTERFACE)
target_include_directories(ufork_word INTERFACE ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_link_libraries(ufork_word INTERFACE ufork_options)

# Reading and writing uFork ELF files.
add_library(ufork_elf STATIC
    src/elf/dynamic.cpp
    src/elf/header.cpp
    src/elf/load_error.cpp
    src/elf/notes.cpp
    src/elf/relr.cpp
    src/elf/symbols.cpp
    src/elf/writer.cpp)
target_link_libraries(ufork_elf PUBLIC ufork_word)

# The machine: memory, sponsors, scheduler, interpreter, collector, devices.
add_library(ufork_core STATIC
    src/core/machine.cpp src/core/interpret.cpp src/core/queues.cpp src/core/sponsor.cpp src/core/actor.cpp src/core/scheduler.cpp src/core/gc.cpp src/core/device.cpp src/core/printer.cpp src/core/disasm.cpp src/core/clock.cpp src/core/native.cpp)
target_link_libraries(ufork_core PUBLIC ufork_word)

# The JIT compiler: AArch64 only, elsewhere it reports that there is none.
# A universal macOS build is decided by its first architecture.
set(furca_target "${CMAKE_SYSTEM_PROCESSOR}")
if(APPLE AND CMAKE_OSX_ARCHITECTURES)
    list(GET CMAKE_OSX_ARCHITECTURES 0 furca_target)
endif()
if(furca_target MATCHES "^(aarch64|arm64)$")
    add_library(ufork_jit STATIC src/jit/compiler.cpp src/jit/code_memory.cpp)
    set(UFORK_JIT_AVAILABLE 1)
else()
    add_library(ufork_jit STATIC src/jit/unsupported.cpp)
    set(UFORK_JIT_AVAILABLE 0)
endif()
target_sources(ufork_jit PRIVATE src/jit/cache.cpp src/jit/build_id.cpp)
target_link_libraries(ufork_jit PUBLIC ufork_core)
# The cache of native code names the build that made it. On macOS, the linker
# always writes an id.
if(NOT APPLE)
    target_link_options(ufork_jit INTERFACE LINKER:--build-id=sha1)
endif()

# The static and the dynamic loader.
add_library(ufork_loader STATIC
    src/loader/loader.cpp src/loader/dynamic.cpp src/loader/rom_alloc.cpp src/loader/unload.cpp)
target_link_libraries(ufork_loader PUBLIC ufork_core ufork_elf)

# The core devices on a POSIX host.
add_library(ufork_devices STATIC
    src/devices/debug.cpp src/devices/clock.cpp src/devices/timer.cpp src/devices/io.cpp src/devices/random.cpp src/devices/blob.cpp src/devices/host.cpp src/devices/sandbox.cpp src/devices/fs.cpp)
target_link_libraries(ufork_devices PUBLIC ufork_core)

# The command-line tool: its logic in a library, so that tests can call it.
add_library(furca_cli STATIC
    src/cli/options.cpp src/cli/cli.cpp src/cli/report.cpp src/cli/info.cpp)
target_link_libraries(furca_cli PUBLIC ufork_loader ufork_devices ufork_jit)

add_executable(furca-emu
    src/cli/main.cpp)
target_link_libraries(furca-emu PRIVATE furca_cli)

if(FURCA_EMU_TESTS)
    enable_testing()
    add_subdirectory(tests)
endif()

if(FURCA_EMU_FUZZ)
    add_subdirectory(fuzz)
endif()
