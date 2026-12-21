## ADDED Requirements

### Requirement: Supported platforms
`furca-emu` SHALL build with the `dev` preset, with sanitizers and warnings as errors, and pass all of its `ctest` tests on:
- x86-64 Linux with GCC 12;
- x86-64 Linux with Clang 16 and libc++;
- AArch64 Linux with GCC 12, natively and cross-compiled with the tests run under `qemu-user`;
- macOS on Apple silicon with Apple Clang.

#### Scenario: CI is green
- **WHEN** a commit that changes `emu/` or the emulator workflow is pushed
- **THEN** every platform job of `.github/workflows/emulator.yml` builds `emu/` and passes all tests

#### Scenario: Failure names the platform
- **WHEN** a test fails on one platform only
- **THEN** the job of that platform fails, and the other jobs still run to their end

### Requirement: Checks besides the tests
The emulator workflow SHALL also pass its format check with `clang-format` 18, its `clang-tidy` check of `src/`, and a fuzz run of one minute for each of `load_fuzz` and `run_fuzz`, started from the seeds that `make_seeds` writes.

#### Scenario: Fuzz job finds a crash
- **WHEN** a fuzz target crashes, leaks or hits undefined behaviour within its minute
- **THEN** the fuzz job fails and its log holds the input that did it

#### Scenario: Unformatted file
- **WHEN** a file under `include`, `src`, `tests` or `fuzz` differs from what `clang-format` 18 makes of it
- **THEN** the lint job fails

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
