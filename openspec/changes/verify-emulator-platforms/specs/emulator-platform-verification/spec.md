## ADDED Requirements

### Requirement: Supported platforms
`furca-emu` SHALL build with the `dev` preset, with sanitizers and warnings as errors, and pass all of its `ctest` tests on:
- AArch64 Linux with GCC 12;
- AArch64 Linux with Clang 16 and libc++;
- macOS on Apple silicon with Apple Clang.

The emulator workflow SHALL check the Linux platforms. macOS SHALL be checked by hand, and the result SHALL be recorded with the date, the macOS release and the compiler version.

#### Scenario: CI is green
- **WHEN** a commit with sources in `emu/` that no earlier run has passed with is pushed, or the emulator workflow is started by hand
- **THEN** every platform job of `.github/workflows/emulator.yml` builds `emu/` and passes all tests

#### Scenario: Check on macOS
- **WHEN** the `dev` preset is built and `ctest --preset dev` is run by hand on a Mac with Apple silicon
- **THEN** all tests pass, and the result is recorded

#### Scenario: Failure names the platform
- **WHEN** a test fails in the job of one platform only
- **THEN** the job of that platform fails, and the other jobs still run to their end

### Requirement: Checks besides the tests
The emulator workflow SHALL also pass its format check with `clang-format` 18, its `clang-tidy` check of `src/`, and a fuzz run of one minute for each of `load_fuzz`, started from the seeds that `make_seeds` writes, `run_fuzz` and `jit_fuzz`.

#### Scenario: Fuzz job finds a crash
- **WHEN** a fuzz target crashes, leaks or hits undefined behaviour within its minute
- **THEN** the fuzz job fails and its log holds the input that did it

#### Scenario: Unformatted file
- **WHEN** a file under `include`, `src`, `tests` or `fuzz` differs from what `clang-format` 18 makes of it
- **THEN** the lint job fails

### Requirement: JIT compiler on every platform
On every AArch64 platform the `ctest` tests SHALL include those of the JIT compiler. Before `--jit auto` becomes the default, they SHALL also have passed on a Raspberry Pi, where `emu/tools/bench.sh` SHALL have shown at least twice the speed of the interpreter. On x86-64 Linux `emu/` SHALL build without the JIT compiler and pass its tests, checked by hand.

#### Scenario: JIT tests in CI
- **WHEN** the emulator workflow runs on AArch64 Linux
- **THEN** the JIT tests, and the tests that run again with everything compiled, are among those that pass

#### Scenario: x86-64 Linux
- **WHEN** `furca-emu run` gets `--jit on` on x86-64 Linux
- **THEN** it says that this host has no JIT compiler and exits with status 64

#### Scenario: Too slow on the Pi
- **WHEN** the benchmark on the Raspberry Pi shows less than twice the speed of the interpreter
- **THEN** the numbers are recorded and the default stays `--jit off`

### Requirement: Raspberry Pi check
Before a phase of the emulator design (§12) counts as done, `furca-emu` SHALL be built natively on a Raspberry Pi with 64-bit Raspberry Pi OS and its default compiler, pass all tests there, and run the 64-bit hello image of base §10.4. The result SHALL be recorded with the date, the board, the OS release and the compiler version.

#### Scenario: Hello on the Pi
- **WHEN** `furca-emu run` runs the hello image on the Raspberry Pi
- **THEN** standard error shows `#hello` and the exit status is 0

#### Scenario: Language level confirmed
- **WHEN** the default compiler of the Raspberry Pi OS release builds `emu/` without changes
- **THEN** decision P8 of `docs/dev/emulator.md` records the release and the compiler version, and no longer says that the check is still to be done

#### Scenario: Compiler too old
- **WHEN** the default compiler of the Raspberry Pi OS release cannot build `emu/`
- **THEN** the result is recorded with the first error, and P8 is reopened instead of the code being changed silently
