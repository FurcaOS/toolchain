# ci-workflows Specification

## Purpose

When the GitHub workflows compile and test, the parts of the compiler workflow, and which results of earlier runs they use.

## Requirements

### Requirement: Nothing to compile without changed sources
The workflows SHALL compile and test nothing when the sources of a push passed before in the same workflow, on any branch. The sources of a workflow are the files in the folders that it builds from, except `*.md`, `LICENSE` and the files of the workflow itself. The job that finds this SHALL name the earlier run or runs.

#### Scenario: Only texts
- **WHEN** a push changes only `compile/README.md` and files in `docs/`
- **THEN** no workflow starts

#### Scenario: Merge of a tested branch
- **WHEN** a branch passed its workflows and is merged to `main` without other changes
- **THEN** the runs on `main` skip all jobs that compile, and pass

### Requirement: Parts of the compiler workflow
The compiler workflow SHALL consist of the parts emulator program, linker image, tests of the compiler, compiler images, standard library and `furca-docc`. A part SHALL run when its files or those of a part that it uses differ from those of every earlier run in which it passed, and SHALL be skipped otherwise. Parts that do not use each other SHALL be able to run at the same time. When a part fails, the parts that do not use it SHALL still run.

#### Scenario: Change in the standard library
- **WHEN** a push changes only a module in `std/`, and the other parts passed before
- **THEN** the jobs of the standard library and of `furca-docc` run, and those of the emulator, the linker and the compiler are skipped

#### Scenario: Change in furca-docc
- **WHEN** a push changes only files in `docc/`
- **THEN** only the job of `furca-docc` runs

#### Scenario: Change in the linker
- **WHEN** a push changes a module of the linker in `link/`
- **THEN** all parts but the emulator program run

#### Scenario: Tests of another folder
- **WHEN** a push changes only files in `compile/tests/`
- **THEN** both parts of the compiler run and the standard library is tested with the new images, while the emulator program, the linker and `furca-docc` are skipped

#### Scenario: Fix after a failure
- **WHEN** the test of the standard library failed in a run in which the compiler passed, and the next push changes only `std/`
- **THEN** the compiler is neither compiled nor tested again

### Requirement: Results of earlier parts
A part that passes SHALL keep its result under a name that contains the part and a hash of its sources, those of the parts that it uses included. A part that uses another one SHALL take the result from the same run or, when that part was skipped, from the earlier run in which it passed. Results SHALL be found from every branch of the repository. A result of a run from another repository SHALL NOT be used.

#### Scenario: Image from another branch
- **WHEN** the compiler passed on one branch, and a new branch from it changes only `std/`
- **THEN** the standard library is built with the compiler and linker images of the first branch's run

#### Scenario: Pull request from a fork
- **WHEN** a run for a pull request from a fork uploads an artifact with the name of a part and its hash
- **THEN** no run of another branch uses it

#### Scenario: Expired result
- **WHEN** GitHub has deleted the compiler images, and a push changes only `std/`
- **THEN** the compiler images are built again, and the run passes

### Requirement: Complete lists of files
Each job of the compiler workflow SHALL have only the files of its part in its working directory. A list that names a file or folder that does not exist SHALL be an error.

#### Scenario: Forgotten dependency
- **WHEN** a commit makes `docc/run-tests.sh` read a file in `emu/tests/`, and the list of the part does not name it
- **THEN** the job of `furca-docc` fails, because the file is missing

#### Scenario: Renamed folder
- **WHEN** a folder on a list is renamed and the list is not
- **THEN** the first job fails and names the folder

### Requirement: Everything on demand
A run that is started by hand SHALL compile and test all parts. So SHALL a run that cannot look up the earlier results.

#### Scenario: Started by hand
- **WHEN** the compiler workflow is started by hand for a commit that passed before
- **THEN** all jobs run, and the later parts use the images of this run

#### Scenario: Search fails
- **WHEN** the request for the earlier results fails
- **THEN** the run says so and builds all parts
