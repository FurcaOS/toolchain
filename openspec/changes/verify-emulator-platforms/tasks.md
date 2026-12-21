## 1. Takeover

- [ ] 1.1 Confirm that task group 43 ("Phase 1 checkpoint") is gone from `add-furca-emulator/tasks.md`, and that its two tasks are covered by groups 2 to 4 here

## 2. Local preparation

- [ ] 2.1 Reformat `include`, `src`, `tests` and `fuzz` with `clang-format` 18 (a container or `pip install clang-format==18.*`), and check that only whitespace changes
- [ ] 2.2 Run `clang-tidy` 18 over `src/` with the `release` preset as the lint job does, and fix its findings with tests where behaviour changes

## 3. CI on all platforms (was 43.1)

- [ ] 3.1 Push the branch and start the emulator workflow; note the run's URL
- [ ] 3.2 Fix failures of the `linux` jobs (GCC 12, Clang 16 with libc++, AArch64), each with the job and the first error in the commit message
- [ ] 3.3 Fix failures of the `aarch64-qemu`, `macos`, `fuzz` and `lint` jobs the same way; keep any fuzz crash input as a regression test
- [ ] 3.4 Rerun until every job is green, and record the run's URL and date in the PR description

## 4. Raspberry Pi (was 43.2)

- [ ] 4.1 On a Raspberry Pi 3, 4 or 5 with 64-bit Raspberry Pi OS, install `cmake` and `ninja-build`, and note the board, the OS release and `g++ --version`
- [ ] 4.2 Build with `cmake --preset dev && cmake --build --preset dev` and run `ctest --preset dev`; record the result, and any `sysctl` that ASan needed
- [ ] 4.3 Write the hello image with the test writer, run `furca-emu run hello.elf`, and check that it prints `#hello` and exits with 0
- [ ] 4.4 Put the results of 4.1 to 4.3 in the PR description

## 5. Record

- [ ] 5.1 Update decision P8 in `docs/dev/emulator.md` §13 with the Raspberry Pi OS release and compiler version, or reopen it if the build failed
