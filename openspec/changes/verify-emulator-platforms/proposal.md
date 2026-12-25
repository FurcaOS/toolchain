## Why

The change `add-furca-emulator` built and tested `furca-emu` on one macOS machine. Its phase 1 checkpoint, task group 43, needs a CI run on Linux and a build on a Raspberry Pi, and neither can be done from that machine. Moving the checkpoint into a change of its own lets `add-furca-emulator` be archived with its code, while the checks stay tracked until someone with the hardware and a pushed branch runs them. The JIT compiler of `add-emulator-jit` was also built on that machine, and its open checks need the same runs and the same hardware.

## What Changes

- Take over task group 43 ("Phase 1 checkpoint") of `add-furca-emulator`, and remove the group from that change's `tasks.md`.
- Verify that every job of `.github/workflows/emulator.yml` passes:
  - AArch64 Linux with GCC 12;
  - AArch64 Linux with Clang 16 and libc++;
  - the one-minute fuzz runs;
  - format and `clang-tidy`.
- Build `emu/` natively on a Raspberry Pi with 64-bit Raspberry Pi OS. Run the tests and the hello image there, and record the results and the compiler version, which closes the open check of decision P8.
- Run the tests on macOS on Apple silicon by hand, because the workflow has no macOS job.
- Take over the open tasks of `add-emulator-jit`: run the JIT tests on AArch64 Linux and on the Raspberry Pi, check that x86-64 Linux works without a JIT compiler, and measure the speed on the Raspberry Pi. If decision J10 is met, make `--jit auto` the default.
- Fix whatever these runs find, in the emulator or in the workflow.

## Capabilities

### New Capabilities

- `emulator-platform-verification`: the platforms on which `furca-emu` must build and pass its tests, how that is checked (CI and a manual check on a Raspberry Pi), and how a result is recorded.

### Modified Capabilities

None. `add-furca-emulator` is not archived yet; its specs do not change, only its task list loses group 43. If the default of `--jit` changes, a delta of `emulator-cli` is added then.

## Non-goals

- New platforms: 32-bit ARM, Windows and other operating systems stay out of scope (emulator design §1).
- Performance measurements other than the JIT benchmark that decision J10 asks for.
- Making the Raspberry Pi check automatic, for example with a self-hosted runner.
- Changing what the tests test.

## Impact

- `openspec/changes/add-furca-emulator/tasks.md`: group 43 removed.
- `.github/workflows/emulator.yml` and `emu/`: only fixes that the runs call for.
- `docs/dev/emulator.md` §13 (P8): the Raspberry Pi result replaces "still to be done".
- `emu/` and `docs/dev/emulator.md` §7.6, §10.2 and §13 (J10): the Raspberry Pi numbers and, if J10 is met, the new default of `--jit`.
- Needs `add-emulator-jit` on the pushed branch.
- Needs a pushed branch for CI, access to an x86-64 Linux machine and to a Mac with Apple silicon, and access to a Raspberry Pi 3, 4 or 5 with 64-bit Raspberry Pi OS.
