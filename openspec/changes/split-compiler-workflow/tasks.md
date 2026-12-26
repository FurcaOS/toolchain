Each group is a chunk of at most ten minutes of work, without the time of workflow runs. The work happens on a branch of its own from `main`.

## 1. Table of the parts (D1, D3)

- [ ] 1.1 Write `.github/parts.sh` with the table: files as patterns and used parts
- [ ] 1.2 Report a pattern that matches nothing in the commit as an error
- [ ] 1.3 Compute the key of a part from its files, the runner image and the keys of the parts that it uses

## 2. Search for results (D2, D6, D7)

- [ ] 2.1 Look up each part's artifact by name; accept only one that has not expired and comes from this repository
- [ ] 2.2 Write key, run and patterns of each part to the outputs, and name the runs that are used
- [ ] 2.3 Build all parts for a run started by hand and when the search fails

## 3. Tests of the script

- [ ] 3.1 In a clone made like the workflow's checkout, change one file for each row of the table and compare the keys that change with those expected
- [ ] 3.2 Check texts, a removed file, a changed mode, a wrong pattern, no `gh`, and a run started by hand

## 4. Lists of the remaining parts (D1, D4)

- [ ] 4.1 Run `compile/run-tests.sh` and, at the same time, `compile/bootstrap.sh` in clones with only the files of their parts
- [ ] 4.2 Build `furca-emu` in a clone without `emu/tests/` and `emu/fuzz/`
- [ ] 4.3 Correct the table by what these runs find missing

## 5. Jobs for programs and images (D4, D5)

- [ ] 5.1 Write the jobs `sources` and `emulator`, with sparse checkout and artifact
- [ ] 5.2 Write the job `linker`
- [ ] 5.3 Write the jobs `compiler-tests` and `compiler`, with the options for the JIT compiler as today

## 6. Jobs for the library and furca-docc (D5)

- [ ] 6.1 Write the job `library`, with the images from this or an earlier run
- [ ] 6.2 Write the job `docc`
- [ ] 6.3 Leave `emu/tests/**` and `emu/fuzz/**` out of the path filter, and update the comment at the top of the file
- [ ] 6.4 Check the workflow with `actionlint`

## 7. Linker workflow

- [ ] 7.1 Add `compile/furca-compile` to the path filters and to the call of `.github/sources-tested.sh` in `linker.yml`

## 8. Trial on GitHub

- [ ] 8.1 Push the branch and start the compiler workflow by hand: all parts run and pass
- [ ] 8.2 On a temporary branch, change a file in `std/`: only `library` and `docc` run, with the images of 8.1
- [ ] 8.3 There, change a file in `docc/`: only `docc` runs
- [ ] 8.4 There, take both changes back: all parts are skipped
- [ ] 8.5 There, make a library test fail and then repair it: the compiler's parts stay skipped
- [ ] 8.6 Compare the times with those in the proposal and correct them there
- [ ] 8.7 Delete the temporary branch
