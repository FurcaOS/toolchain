# libFuzzer targets (Clang only). The libraries are instrumented through
# ufork_options; see the top-level CMakeLists.txt.
foreach(target load_fuzz run_fuzz)
    add_executable(${target} ${target}.cpp)
    target_link_libraries(${target} PRIVATE ufork_loader ufork_devices ufork_options)
    target_include_directories(${target} PRIVATE ${PROJECT_SOURCE_DIR}/tests)
    target_link_options(${target} PRIVATE -fsanitize=fuzzer)
endforeach()

# The seed corpus: make_seeds <directory>.
add_executable(make_seeds make_seeds.cpp)
target_link_libraries(make_seeds PRIVATE ufork_elf ufork_options)
target_include_directories(make_seeds PRIVATE ${PROJECT_SOURCE_DIR}/tests)
target_link_options(make_seeds PRIVATE -fsanitize=fuzzer-no-link)

# The JIT compiler against the interpreter, and the files that keep its code.
if(UFORK_JIT_AVAILABLE)
    foreach(target jit_fuzz cache_fuzz)
        add_executable(${target} ${target}.cpp)
        target_link_libraries(${target} PRIVATE ufork_jit ufork_devices ufork_options)
        target_include_directories(${target} PRIVATE ${PROJECT_SOURCE_DIR}/tests)
        target_link_options(${target} PRIVATE -fsanitize=fuzzer)
    endforeach()
endif()
