## Context

`add-furca-emulator` implemented `furca-emu` and its CI workflow, `.github/workflows/emulator.yml`, but the work was done and tested on one macOS machine. Task group 43 of that change, the phase 1 checkpoint, asks for two checks that the machine could not do: a green CI run, and a native build on a Raspberry Pi. The workflow has never run. It has these jobs:
- `linux`: AArch64 on `ubuntu-24.04-arm`, with GCC 12 and with Clang 16 and libc++;
- `fuzz` and `lint`, also on `ubuntu-24.04-arm`.

## Goals / Non-Goals

**Goals:**
- Run every job of the workflow once on a pushed branch and fix what fails.
- Build and test natively on a Raspberry Pi once, and record the result in the PR and in P8 of `docs/dev/emulator.md`.
- Let `add-furca-emulator` and `add-emulator-jit` be archived without open tasks.
- Check the JIT compiler on AArch64 Linux, on macOS and on the Raspberry Pi, and decide the default of `--jit` by decision J10.

**Non-Goals:**
- Automating the Raspberry Pi check, new platforms, benchmarks other than that of the JIT compiler.

## Decisions

- **A change of its own, not a task left open in `add-furca-emulator`.** The checks need a pushed branch and hardware, so they can take a while. A separate change lets the emulator change be archived now, while these checks stay visible in `openspec list`. The alternative was to archive with an unchecked group, which OpenSpec would flag and which would hide the work.
- **The Raspberry Pi check stays manual.** A self-hosted runner on a Pi would make it repeatable, but it needs a machine that is always on and a registered runner. One manual run per design phase is enough until the JIT work makes AArch64 behaviour matter more. The result goes into the PR description, so it is reviewed with the code.
- **The emulator workflow is the reference for CI.** Forgejo and Gitea Actions read `.github/workflows` too. A green run on any of these hosts counts, if it ran every job on 64-bit ARM.
- **Fixes go into this change.** A failure that the runs find, such as a sanitizer report that only shows on Linux or a `clang-tidy` finding, is fixed here with a test, not in a follow-up change. A failure that needs a design decision is recorded and raised instead.

- **The JIT compiler's default is decided here.** J10 wants the tests to pass on all hosts and at least twice the interpreter's speed on Apple silicon and on a Raspberry Pi. Apple silicon is measured; the rest comes from this change's runs. Until then `add-emulator-jit` specifies `off`, which is what the code does. The delta for `auto` is written only if J10 is met, so that no spec promises an unproven default.

## Risks / Trade-offs

- **All CI jobs run on 64-bit ARM**, so nothing checks x86-64 Linux automatically → build and test there by hand before relying on it.
- **CI has no macOS job**, because GitHub found no macOS runner and cancelled the jobs, so nothing checks macOS and its part of the JIT compiler automatically → run the tests by hand on Apple silicon, and record the result.
- **Clang 16 with libc++ may lack a library feature** the code uses (P8 allows only what GCC 12 and Clang 16 implement) → fix the code to the common subset, as P8 requires.
- **ASan on kernels with high mmap entropy** fails at start → the workflow already sets `vm.mmap_rnd_bits=28`; on the Pi, the same `sysctl` may be needed, and it is recorded if so.
- **The formatter's version:** files were formatted with a newer `clang-format` than CI's 18, so the lint job may fail on formatting only → reformat with version 18.
- **Newer Clang warns more:** it reports `-Wmissing-designated-field-initializers` for aggregates initialized in part → if a CI compiler warns, fill the fields or turn the warning off for that compiler only.
