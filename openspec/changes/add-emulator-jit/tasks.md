Each task takes at most about ten minutes of work, not counting long test runs.

## 1. Baseline

- [ ] 1.1 Add `emu/tools/bench.sh`: compile three fixed toolchain modules and link one program with `--stats`, three runs each, and print the median time and the instructions per second
- [ ] 1.2 Record the interpreter's numbers on Apple silicon in `docs/dev/emulator.md`
- [ ] 1.3 Record them on a Raspberry Pi, with the model and OS release (needs the hardware)

## 2. Options and interface

- [ ] 2.1 Add `Config::jit` (off, automatic, on), `jit_threshold`, `jit_code_limit` and the test switches to `config.hpp`
- [ ] 2.2 Define the interface `NativeCompiler` in `include/ufork/core/native.hpp` and let `Machine` own one
- [ ] 2.3 Define `NativeState` with `static_assert`s on its offsets, and fill it from the machine
- [ ] 2.4 Add the CMake library `ufork_jit` with a stub for unsupported hosts, and link it into `furca_cli`
- [ ] 2.5 Parse `--jit auto|on|off`, default `off` for now; reject `on` with `--trace` and on unsupported hosts; tests for each case
- [ ] 2.6 Print the second `--stats` line when the JIT compiler was active, with tests

## 3. Encoder

- [ ] 3.1 Encode moves, constants and register arithmetic, with tests against words from the LLVM assembler
- [ ] 3.2 Encode loads, stores and pairs, with tests including the limits of their offsets
- [ ] 3.3 Encode logical, shift and bit-field instructions, with tests
- [ ] 3.4 Encode compares, conditional selects, branches, calls and returns, with tests
- [ ] 3.5 Add labels with forward and backward fix-ups; test branches at the limit of their range

## 4. Executable memory

- [ ] 4.1 Implement the region for Linux with `mmap` and `mprotect`, using the page size of the running system
- [ ] 4.2 Implement it for macOS with `MAP_JIT` and `pthread_jit_write_protect_np`
- [ ] 4.3 Clear the instruction cache after writing; test by overwriting and re-executing a function many times
- [ ] 4.4 Report a refused mapping to the caller; test the fallback of `auto` and the error of `on` with an injected failure

## 5. Entering and leaving native code

- [ ] 5.1 Emit the entry and exit sequences for the C calling convention; test that callee-saved registers survive
- [ ] 5.2 Count entry points in the cache entry and call the compiler at the threshold
- [ ] 5.3 Enter native code from the run loop only with one continuation and an empty event queue
- [ ] 5.4 Compute the step budget from the step limit, pending device work and the garbage check
- [ ] 5.5 Add steps, instructions, cycles and memory of a stretch to the machine's counts
- [ ] 5.6 Keep the interpreter while a trace function is set or the decoded cache is off, with tests

## 6. Differential test harness

- [ ] 6.1 Write `tests/support/differential.hpp`: run a ROM in two machines and compare output, audits, signals, quotas, steps and instructions
- [ ] 6.2 Compare RAM graphs up to addresses, starting at the roots
- [ ] 6.3 Register the instruction tests a third time with threshold 1 and the JIT compiler on

## 7. Units

- [ ] 7.1 Collect the blocks reachable from an entry point, limited in size and to one file's range, with tests
- [ ] 7.2 Compute for each block the cycles, the quads to charge and the most quads it allocates, with tests
- [ ] 7.3 Emit the check at the start of a block, and the return to the interpreter when it fails
- [ ] 7.4 Emit the return before an instruction in the middle of a block, with the charges up to there

## 8. Stack model

- [ ] 8.1 Implement the model with constants, registers and RAM entries, without code generation, with tests
- [ ] 8.2 Emit loading stack entries from RAM with type and bounds checks
- [ ] 8.3 Emit allocation from the free list, with a helper for the other cases; test with `move_ram_on_alloc`
- [ ] 8.4 Emit writing the model back at the end of a block
- [ ] 8.5 Handle too few registers by writing back the lowest entries, with a test of a deep stack
- [ ] 8.6 Add the checked mode that traps on accesses out of bounds

## 9. Stack instructions

- [ ] 9.1 Translate `push`, `drop` and `debug`, with differential tests
- [ ] 9.2 Translate `pick` with positive, negative and zero operands, with differential tests
- [ ] 9.3 Translate `roll` in both directions, including a stack that is too short
- [ ] 9.4 Translate `dup`, with differential tests

## 10. Values and control flow

- [ ] 10.1 Translate `eq`, `typeq` and `assert`, with differential tests
- [ ] 10.2 Translate `cmp`, including operands that are not fixnums
- [ ] 10.3 Translate `alu` `not`, `and`, `or`, `xor`, `add`, `sub` and `mul`, with wrap-around tests at both ends of the range
- [ ] 10.4 Translate the shifts and rotations, with counts of 0, 62, 63, 64 and negative counts
- [ ] 10.5 Translate `alu div`, with every combination of signs and a divisor of 0
- [ ] 10.6 Translate `if` with branches inside and outside the unit
- [ ] 10.7 Translate `jump` through the table of native entries

## 11. Memory instructions

- [ ] 11.1 Translate `nth`, `msg` and `state` for positive, negative and zero operands
- [ ] 11.2 Translate `pair`, with differential tests
- [ ] 11.3 Translate `part`, with differential tests
- [ ] 11.4 Translate `quad` for making quads, including a wrong type or arity
- [ ] 11.5 Translate `quad` for taking quads apart

## 12. Lifetime and collection

- [ ] 12.1 Drop native code when a ROM range is written, cleared or unloaded; test a reload at the same base
- [ ] 12.2 Drop all native code when the region is full; test with a tiny limit
- [ ] 12.3 Drop units that return to the interpreter too often, with a test
- [ ] 12.4 Extend the collector's margin near the maximum of RAM, and test the scenario of the long transaction in native code

## 13. Scheduling and quota tests

- [ ] 13.1 Test step limits that fall on each instruction of a compiled block
- [ ] 13.2 Test cycle and memory quotas that run out at each instruction of a compiled block
- [ ] 13.3 Test two actors computing at the same time, and a timer in a deterministic run

## 14. Whole programs

- [ ] 14.1 Run the loader, device and command-line tests with threshold 1
- [ ] 14.2 Add the fuzz target `jit_fuzz` that compares both machines; run it for an hour and keep every finding as a test
- [ ] 14.3 Compile all toolchain modules with `--jit on` and `--jit off`, and compare the objects
- [ ] 14.4 Run both bootstraps and both test suites with `--jit on`

## 15. Speed

- [ ] 15.1 Run the benchmark on Apple silicon and record time, share of native instructions and code size
- [ ] 15.2 Tune the threshold and the unit size, and record what was tried
- [ ] 15.3 If the goal is missed, profile, and extend the design with what the profile shows before writing more code

## 16. Platforms

- [ ] 16.1 Run the JIT tests in CI on AArch64 Linux with GCC 12 and Clang 16, and on macOS
- [ ] 16.2 Add `jit_fuzz` for one minute to CI on AArch64 Linux
- [ ] 16.3 Check by hand, since CI has no x86-64 job, that x86-64 Linux builds, runs its tests, and rejects `--jit on`
- [ ] 16.4 Build on a Raspberry Pi with 64-bit Raspberry Pi OS, run all tests and the benchmark, and record the results (needs the hardware)

## 17. Documentation and default

- [ ] 17.1 Describe the JIT compiler in `docs/dev/emulator.md` §1, §3 and §7.5, and add decisions J1 to J10 to §13
- [ ] 17.2 Document `--jit` and the second `--stats` line in §10 and in the usage text
- [ ] 17.3 Switch the default to `auto` if 14.4, 15.1, 16.1 and 16.4 meet decision J10; otherwise change the specification's default to `off`
- [ ] 17.4 Rerun both bootstraps and test suites with the new default, and check `openspec validate add-emulator-jit --strict`
