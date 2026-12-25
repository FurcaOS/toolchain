## 1. Takeover

- [ ] 1.1 Confirm that task group 43 ("Phase 1 checkpoint") is gone from `add-furca-emulator/tasks.md`, and that its two tasks are covered by groups 2 to 4 here

## 2. Local preparation

- [ ] 2.1 Reformat `include`, `src`, `tests` and `fuzz` with `clang-format` 18 (a container or `pip install clang-format==18.*`), and check that only whitespace changes
- [ ] 2.2 Run `clang-tidy` 18 over `src/` with the `release` preset as the lint job does, and fix its findings with tests where behaviour changes

## 3. CI (was 43.1)

- [ ] 3.1 Push the branch and start the emulator workflow; note the run's URL
- [ ] 3.2 Fix failures of the `linux` jobs (GCC 12, Clang 16 with libc++), each with the job and the first error in the commit message
- [ ] 3.3 Fix failures of the `fuzz` and `lint` jobs the same way; keep any fuzz crash input as a regression test
- [ ] 3.4 Rerun until every job is green, and record the run's URL and date in the PR description

## 4. Raspberry Pi (was 43.2)

- [ ] 4.1 On a Raspberry Pi 3, 4 or 5 with 64-bit Raspberry Pi OS, install `cmake` and `ninja-build`, and note the board, the OS release and `g++ --version`
- [ ] 4.2 Build with `cmake --preset dev && cmake --build --preset dev` and run `ctest --preset dev`; record the result, and any `sysctl` that ASan needed
- [ ] 4.3 Write the hello image with the test writer, run `furca-emu run hello.elf`, and check that it prints `#hello` and exits with 0
- [ ] 4.4 Put the results of 4.1 to 4.3 in the PR description

## 5. Record

- [ ] 5.1 Update decision P8 in `docs/dev/emulator.md` §13 with the Raspberry Pi OS release and compiler version, or reopen it if the build failed

## 6. JIT compiler (moved from `add-emulator-jit`)

- [ ] 6.1 Check that the executable memory for Linux (`mmap` and `mprotect`, with the page size of the running system) builds and passes its tests (was 4.1; written, but never compiled on Linux)
- [ ] 6.2 Run the JIT tests in CI on AArch64 Linux with GCC 12 and Clang 16 (was 16.1; macOS is 6.8)
- [ ] 6.3 Check by hand, since CI has no x86-64 job, that x86-64 Linux builds, runs its tests, and rejects `--jit on` (was 16.3)
- [ ] 6.4 On the Raspberry Pi of group 4, build the `release` preset, run all tests with the JIT compiler, and record the results (was 16.4)
- [ ] 6.5 Run `emu/tools/bench.sh` there with `--jit off` and with `--jit on`, and record the numbers with the model and the OS release in `docs/dev/emulator.md` §7.6 (was 1.3 and 16.4)
- [ ] 6.6 If 6.2, 6.4, 6.5 and 6.8 meet decision J10, switch the default to `--jit auto` in the code, the usage text, its tests and `docs/dev/emulator.md`, and add a delta of the `emulator-cli` spec to this change; otherwise keep `off` and record why (was 17.3)
- [ ] 6.7 If the default changed, rerun both bootstraps and both test suites with it, and check `openspec validate verify-emulator-platforms --strict` (was 17.4)
- [ ] 6.8 Before 6.6, run `ctest --preset dev`, which includes the JIT tests, by hand on a Mac with Apple silicon, since CI has no macOS job; record the date, the macOS release and the compiler version in the PR description
- [ ] 6.9 On the Raspberry Pi of group 4, run `emu/tools/bench.sh` with `--jit on` and `FURCA_BENCH_CACHE=cold` and `warm`, the latter also after a restart, when the files are not in the page cache, and record the numbers in `docs/dev/emulator.md` §7.6 (from `cache-jit-native-code`)
