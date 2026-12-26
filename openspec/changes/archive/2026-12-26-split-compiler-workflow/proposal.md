## Why

The workflows compile nothing when no source changed. But as soon as any source changes, the compiler workflow compiles everything: a change in `std/` or `docc/` also tests and bootstraps the compiler, which takes 70 to 100 minutes. The parts that such a change needs take about two.

## What Changes

- The one job of `.github/workflows/compiler.yml` becomes six, one for each part: the emulator program, the linker image, the tests of the compiler, the compiler images, the standard library, and `furca-docc`.
- Each part has a list of the files that it reads and of the parts that it uses. It runs only when no earlier run passed with the same files; otherwise its job is skipped.
- A part that passes keeps its result as an artifact: the program or images that it built, or a note that its tests passed. Later runs, on any branch, use them.
- A part that passed counts even when another part of the run failed: a fix in `std/` does not test the compiler again.
- The tests of the compiler and its bootstrap run at the same time.
- Each job checks out only the files on its part's list. A file missing there makes the job fail, so no dependency goes unnoticed.
- A change only in `emu/tests/` or `emu/fuzz/` no longer starts the compiler workflow.
- The linker workflow also starts for `compile/furca-compile`, which `seed/furca` runs and which its path filter misses today.

Time of a run, before in run 51957372817, then in the trial on GitHub:

| Change only in | Before | Then |
|---|---|---|
| `std/` | 71 min | 97 s |
| `docc/` | 71 min | 72 s |
| `compile/`, `link/`, `seed/`, the program in `emu/` | 71 min | at most 42 min, the time of all parts |

A run started by hand still compiles and tests everything.

## Non-goals

- Splitting the emulator workflow or merging the linker workflow into this one. Both keep `.github/sources-tested.sh`.
- Fewer or faster tests, or the JIT compiler in steps that run without it today.
- Compiling single modules only when they changed, inside a part.
- Workflows for other platforms, the book or the VS Code extension.

## Capabilities

### New Capabilities

- `ci-workflows`: when the workflows compile and test, the parts of the compiler workflow, and which results of earlier runs they use.

### Modified Capabilities

None.

## Impact

- `.github/workflows/compiler.yml`: rewritten into jobs for the parts.
- `.github/parts.sh`: new, with the table of the parts and the search for earlier results.
- `.github/workflows/linker.yml`: one more path.
- Artifacts: names change from `furca-compile-Linux` to one name for each part and its sources. GitHub deletes them after 90 days; a part is then built again in the next run.
- Forgejo and Gitea Actions: a run there builds every part, and needs an artifact service that works with GitHub's actions.
- No change to the toolchain itself.
