Each group is a chunk of at most ten minutes of work, without the time of long test runs. Groups 1 to 6 lead to the gate in group 7; the groups after it depend on its result.

## 1. Baseline

- [x] 1.1 Check that `allow-native-code-with-several-handlers` is merged, and start a branch from `main`
- [x] 1.2 Let `emu/tools/bench.sh` also report CPU time, and optionally run each task with a warm cache directory
- [x] 1.3 Record the numbers without a cache on a quiet computer

## 2. Room for native code (D7)

- [x] 2.1 Raise the default of `jit_code_limit` to 32 MiB; check that every branch to the shared code still reaches
- [x] 2.2 Run the emulator tests and the benchmark; no task may get slower

## 3. Taking the region out and in (D1, D9)

- [x] 3.1 Add functions to `NativeCompiler` that hand out the used region and take one over into an empty region through `CodeMemory::write`
- [x] 3.2 Let the machine collect its units, cost table and retreat counts, and restore them all or not at all
- [x] 3.3 Unit tests: a second machine with the same ROM runs the units of the first without compiling them, also with several handlers that run ahead

## 4. Build id (D3)

- [x] 4.1 Read `LC_UUID` of the running program on macOS and the GNU build id on Linux; pass `--build-id` to the linker on Linux
- [x] 4.2 Unit tests: the id is there and is the one that `otool` or `readelf` shows; without an id there is no cache

## 5. The file (D2, D5)

- [x] 5.1 Write and read the format: header, ROM, ranges, units, costs, code, checksum
- [x] 5.2 Check sizes before allocating, then the checksum, build id, settings, ROM, ranges and every unit
- [x] 5.3 Unit tests: a file cut off at each length up to the end of the header and at each part, and one changed byte in each part, are misses
- [x] 5.4 Unit tests: another ROM of the same size, another range, another build id and another setting are misses

## 6. First use

- [x] 6.1 Look for the file at the first native entry point, and write it at the end of the run
- [x] 6.2 Add `--jit-cache DIR` with its usage errors and tests
- [x] 6.3 Add the third line of `--stats`, with tests

## 7. Gate (D10)

- [x] 7.1 Measure the four toolchain tasks without, with a cold and with a warm cache on a quiet computer, and the time for the checksum; record all numbers in the design
- [x] 7.2 Decide: `text` and `token` at least 20 % and `resolve` at least 8 % less CPU time, and a cold run within its limit; otherwise stop and report (`resolve` reached 7.5 %; reported, and accepted on 2026-12-25)

## 8. Trust (D4)

- [x] 8.1 Open the directory and the file by descriptors, and check owner, mode, type and links
- [x] 8.2 Refuse a cache directory inside an `--fs` directory and the other way round, comparing the directories themselves
- [x] 8.3 Tests for each condition: mode of directory and file, symbolic link, second hard link, `--fs` above, below and through a link
- [x] 8.4 After a security review: the file-system device refuses the names of cache files in every run, and access control lists of macOS that allow anything are refused; tests for both

## 9. Writing (D6)

- [x] 9.1 Write a temporary file with mode 0600 and rename it; remove it after a failure
- [x] 9.2 Write only without a file or after enough growth, not after native code was dropped, and not beyond three quarters of the limit
- [x] 9.3 Tests: growth over two inputs, no second write, no write after a library was loaded, a directory without write permission
- [x] 9.4 Test: eight runs at the same time leave one valid file and no temporary one
- [x] 9.5 Compile all modules of the toolchain with one cache; choose the growth for writing, and record the size and the number of writes

## 10. Old files (D8)

- [x] 10.1 Set the modification time of a file when it is loaded; delete the oldest beyond 16 after writing
- [x] 10.2 Tests: the right ones go, foreign files stay, a file that disappears in between is no error

## 11. Comparison with the interpreter

- [x] 11.1 Let the differential tests run each generated program a second time with the native code of the first run
- [x] 11.2 Let `jit_fuzz` do the same for a part of its inputs
- [x] 11.3 Add a fuzz target that reads cache files with changed headers and tables, with sanitizers; fuzz both targets for at least 30 minutes of CPU time in parallel jobs
- [x] 11.4 Plant deliberate bugs, at least: no comparison of the ROM, no build id, cost table left out; check that tests catch each

## 12. Checks on the toolchain

- [x] 12.1 All emulator tests in the presets `dev` and `release`
- [x] 12.2 Compile all modules with a cold and a warm cache; the objects equal those of the interpreter byte for byte
- [x] 12.3 Both bootstraps and both test suites with `--jit on` and a cache directory; the images are the same byte for byte
- [x] 12.4 Final numbers of `bench.sh`

## 13. Documentation

- [x] 13.1 `docs/dev/emulator.md` §7.6: the cache, its key, its file and its numbers; the limit of 32 MiB
- [x] 13.2 §10.2 and §10.3: the option and the statistics, with a warning that a cache directory holds code that runs on the host; §11: the tests; §13: the decisions
- [x] 13.3 Add a measurement on a Raspberry Pi, with a cold and a warm page cache, to the tasks of `verify-emulator-platforms`
- [x] 13.4 `openspec validate --all --strict`

## 14. CI

- [x] 14.1 Push the branch, after approval, and see the emulator workflow pass on Linux with GCC 12 and Clang 16
