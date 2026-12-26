## Context

`compiler.yml` has one job. It builds `furca-emu`, bootstraps the linker, tests the compiler, bootstraps it with `--optimize-check`, then builds and tests `std/` and tests `docc/`. A first job, `sources`, skips it when `.github/sources-tested.sh` finds a successful run whose sources in all six folders were the same.

The steps of run 51957372817 took:

| Step | Seconds |
|---|---|
| Install packages | 22 |
| Build `furca-emu` | 63 |
| Bootstrap the linker | 535 |
| Test the compiler | 2454 |
| Bootstrap the compiler | 1119 |
| Test the standard library | 68 |
| Test `furca-docc` | 34 |

Two facts help. Both bootstraps check that their image reproduces itself byte for byte, so an image from an earlier run with the same sources is the image that this run would build. And GitHub lists the artifacts of all branches by name, together with the repository that each came from, while a cache of one branch is hidden from `main`.

## Goals / Non-Goals

**Goals:**
- Each part compiles only when its files, or those of a part that it uses, changed.
- A forgotten dependency fails loudly instead of using an old result.
- One table of the parts, in one place.

**Non-Goals:**
- Other workflows, except for one path of `linker.yml`.
- Less testing of changed sources.

## Decisions

### D1: Six parts

| Part | Files | Uses | Result |
|---|---|---|---|
| `emulator` | `emu/` without `tests/` and `fuzz/` | | `furca-emu` |
| `linker` | `seed/`, `link/` without `tests/`, `compile/furca-compile` | `emulator` | `furca-link.elf` |
| `compiler-tests` | `seed/`, `link/`, `compile/` | `emulator` | note |
| `compiler` | `seed/`, `link/`, `compile/` | `emulator`, `linker` | `furca-compile.elf`, `furca-assemble.elf` |
| `library` | `std/`, `compile/furca-compile`, `compile/furca-assemble`, `link/furca-link` | `emulator`, `linker`, `compiler` | note |
| `docc` | `docc/`, `std/`, `seed/`, `compile/` and `link/` without `tests/` | `emulator` | note |

`*.md` and `LICENSE` belong to no part. The lists of `linker`, `library` and `docc` were tried out: in clones with only these files, `link/bootstrap.sh`, `std/build.sh` with `std/run-tests.sh`, and `docc/run-tests.sh` pass. `seed/furca` runs `compile/furca-compile`, which is why the linker needs that file.

The tests of the compiler and its bootstrap are two parts although they read the same files: neither needs the other, and side by side they take 41 minutes instead of 60.

### D2: Artifacts as results

A part has a key: a hash of the names, modes and contents of its files and of the keys of the parts that it uses. A job that passes uploads an artifact named `<part>-<key>` as its last step. The artifact says that the part passed with these sources, and it holds what later parts need.

An artifact with the name exists exactly when the part passed, so the search is one request for each part, and there is no limit on how far back it looks but the 90 days that GitHub keeps artifacts.

*Alternatives:* comparing the sources of earlier runs, as `.github/sources-tested.sh` does, would have to follow skipped jobs back to the run that made the image. A cache is hidden from other branches. Images in the repository would grow it with each change.

### D3: One table in a script

`.github/parts.sh` holds the table as patterns in the notation of `.gitignore`, such as `/link/` and `!/link/tests/`. The job `sources` runs it once and passes on, for each part, its key, the run that has its result (empty if there is none) and its patterns. They are one JSON object in a single output, which the workflow reads with `fromJSON`. The conditions of the jobs, the names of the artifacts and the checkouts all use it, so the table exists once.

### D4: Jobs see only their files

Each job passes its patterns to `sparse-checkout` of `actions/checkout`. A script that reads a file outside its list then fails on the first run, on the branch that introduced the dependency. Without this, the part would be skipped after a change to that file.

### D5: Skipped parts do not stop others

GitHub skips a job when a job that it needs was skipped. The condition of each part is therefore `!cancelled() && !failure()` and an empty run for its result. When a part fails, those that use it do not run, and the others still do.

Images come from `actions/download-artifact`, with the run that `sources` found or, if there is none, the present one. File modes get lost in artifacts, so the job makes `furca-emu` executable again.

### D6: Trusted results

The images are programs that later jobs run. The search with `gh` accepts only artifacts that have not expired and whose run belongs to this repository (`head_repository_id` equals `repository_id`), since a pull request from a fork can upload artifacts with any name. Within its own run, such a pull request uses what it built itself.

The workflow file is not part of the keys, as decided for `.github/sources-tested.sh`: changing it compiles nothing. Whoever can push to this repository could thus store a result without testing; the same person can push to `main`.

### D7: Fallback

A run started by hand, and one whose search fails, builds all parts. The script prints the reason. A wrong name in the table is an error, because it would hide changes.

## Risks / Trade-offs

- [A result expires after 90 days] → The next run builds the part again, even if its change does not concern it, since a missing result looks like sources that never passed. It costs time but no correctness.
- [The runner image gets a new compiler or library, and an old `furca-emu` runs there] → The name of the image, `ubuntu-24.04-arm`, is part of the key of `emulator`. Updates within that image do not count, as today.
- [A flaky test passes once and is not repeated] → As today; a run by hand repeats it.
- [Six jobs prepare a runner each] → About half a minute each, side by side. Only `emulator` needs CMake and GCC, and only the compiler's parts need LLVM.
- [Forgejo and Gitea may not support the artifact actions] → The present workflow uses `actions/upload-artifact` too. Not tested on either.

## Migration Plan

The first run after the merge finds no results and builds everything. Starting it by hand on `main` fills them in for all branches. To go back, restore `compiler.yml`; `.github/sources-tested.sh` stays for the other workflows.
