include(FetchContent)

# Catch2 v3: an installed package is used if CMake finds one, otherwise it is fetched.
FetchContent_Declare(Catch2
    GIT_REPOSITORY https://github.com/catchorg/Catch2.git
    GIT_TAG v3.7.1
    GIT_SHALLOW TRUE
    FIND_PACKAGE_ARGS 3)
FetchContent_MakeAvailable(Catch2)
include(Catch)

# furca_emu_test(<name> LIBS <targets...> SOURCES <files...>)
function(furca_emu_test name)
    cmake_parse_arguments(T "" "" "LIBS;SOURCES" ${ARGN})
    add_executable(${name} ${T_SOURCES})
    target_link_libraries(${name} PRIVATE ${T_LIBS} ufork_options Catch2::Catch2WithMain)
    target_include_directories(${name} PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
    catch_discover_tests(${name} DISCOVERY_MODE PRE_TEST)
endfunction()

furca_emu_test(word_tests    LIBS ufork_word    SOURCES word/word_test.cpp word/fixnum_test.cpp word/shift_test.cpp)
furca_emu_test(elf_tests     LIBS ufork_elf     SOURCES elf/byte_reader_test.cpp elf/header_test.cpp elf/notes_test.cpp elf/symbols_test.cpp elf/dynamic_test.cpp elf/dynamic_tables_test.cpp elf/relr_test.cpp elf/writer_test.cpp elf/golden_image_test.cpp elf/golden_program_test.cpp)
furca_emu_test(core_tests    LIBS ufork_core    SOURCES core/memory_test.cpp core/alloc_test.cpp core/stack_test.cpp core/decode_test.cpp core/immediate_test.cpp core/stack_instr_test.cpp core/pair_instr_test.cpp core/alu_instr_test.cpp core/dict_instr_test.cpp core/deque_instr_test.cpp core/msg_state_test.cpp core/sponsor_test.cpp core/actor_test.cpp core/scheduler_test.cpp core/suspension_test.cpp core/run_loop_test.cpp core/ported_rust_test.cpp core/ported_rust_sched_test.cpp core/gc_test.cpp core/device_test.cpp core/disasm_test.cpp core/decoded_cache_test.cpp support/cache_switch.cpp)
# The instruction tests once more, with the decoded-instruction cache off.
add_test(NAME core_tests_without_decoded_cache COMMAND core_tests)
set_tests_properties(core_tests_without_decoded_cache PROPERTIES ENVIRONMENT FURCA_DECODED_CACHE=0)
furca_emu_test(loader_tests  LIBS ufork_loader ufork_devices SOURCES loader/check_test.cpp loader/boot_test.cpp loader/os_test.cpp loader/shared_test.cpp loader/modules_test.cpp loader/tags_atoms_test.cpp loader/relocation_test.cpp loader/undo_test.cpp loader/golden_test.cpp loader/protocol_test.cpp loader/unload_test.cpp)
furca_emu_test(devices_tests LIBS ufork_devices SOURCES devices/debug_test.cpp devices/clock_test.cpp devices/timer_test.cpp devices/io_test.cpp devices/random_blob_test.cpp devices/host_test.cpp devices/sandbox_test.cpp devices/fs_test.cpp)
furca_emu_test(cli_tests     LIBS furca_cli     SOURCES cli/options_test.cpp cli/report_test.cpp)
furca_emu_test(cli_e2e_tests LIBS ufork_elf ufork_core SOURCES cli/e2e_test.cpp)
add_dependencies(cli_e2e_tests furca-emu)
target_compile_definitions(cli_e2e_tests PRIVATE UFORK_JIT_AVAILABLE=${UFORK_JIT_AVAILABLE} FURCA_EMU_PATH="$<TARGET_FILE:furca-emu>")

# The JIT compiler: its own tests, and those of the instructions, the loader,
# the devices and the tool once more with every entry point compiled at its
# first execution.
if(UFORK_JIT_AVAILABLE)
    furca_emu_test(jit_tests LIBS ufork_jit ufork_devices SOURCES jit/a64_test.cpp jit/code_memory_test.cpp jit/stack_model_test.cpp jit/differential_test.cpp jit/instructions_test.cpp jit/machine_test.cpp jit/ahead_test.cpp jit/cache_test.cpp)
    target_include_directories(jit_tests PRIVATE ${PROJECT_SOURCE_DIR}/src/jit)
    foreach(suite core_tests loader_tests devices_tests)
        target_sources(${suite} PRIVATE support/jit_switch.cpp)
        target_link_libraries(${suite} PRIVATE ufork_jit)
        add_test(NAME ${suite}_with_jit COMMAND ${suite})
        set_tests_properties(${suite}_with_jit PROPERTIES ENVIRONMENT FURCA_JIT=1)
    endforeach()
    add_executable(furca-emu-jit support/jit_main.cpp)
    target_link_libraries(furca-emu-jit PRIVATE furca_cli)
    add_dependencies(cli_e2e_tests furca-emu-jit)
    add_test(NAME cli_e2e_tests_with_jit COMMAND cli_e2e_tests)
    set_tests_properties(cli_e2e_tests_with_jit PROPERTIES
        ENVIRONMENT "FURCA_EMU=$<TARGET_FILE:furca-emu-jit>")
endif()
