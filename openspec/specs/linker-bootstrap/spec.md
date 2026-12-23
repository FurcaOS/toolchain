# linker-bootstrap Specification

## Purpose

Building the Furca linker from an earlier image of itself: the committed stage-0 linker, the fixed point of the linker linking itself, and the agreement with stage 0 on test inputs.

## Requirements

### Requirement: Stage-0 linker
The repository SHALL contain an image of the Furca linker, `seed/furca-link.elf.gz`, a release build made by `link/bootstrap.sh`. `seed/furca link REQUEST` SHALL run it in `furca-emu`. It SHALL serve to link the linker and the test programs, and as a reference in tests. `seed/update.sh` SHALL replace it by the image that the bootstrap installed.

#### Scenario: Linking the linker
- **WHEN** the linker's modules are compiled for `os` and linked with `seed/furca link`
- **THEN** the result is a static image that `furca-emu run` accepts

#### Scenario: Clean checkout
- **WHEN** the repository is cloned and only `furca-emu` is built
- **THEN** `link/bootstrap.sh` builds the linker without any other compiler or linker

### Requirement: Fixed point
A build script in `link/` SHALL run the bootstrap: compile the linker's modules with stage 0, link them with stage 0 into stage 1, link the same objects with stage 1 into stage 2, compare. When stage 1 and stage 2 differ, because the linker's sources write other images than stage 0, stage 2 SHALL link stage 3, which SHALL be byte-identical to stage 2. The last stage SHALL become `link/build/furca-link.elf`.

#### Scenario: Bootstrap
- **WHEN** `link/bootstrap.sh` runs from a clean tree
- **THEN** it builds stage 1 and stage 2, reports that they are identical, and exits with status 0

#### Scenario: Changed output
- **WHEN** a change to the linker alters the images that it writes
- **THEN** the script links stage 3 with stage 2, reports that those two are identical, and exits with status 0

#### Scenario: Divergence
- **WHEN** the last two stages differ
- **THEN** the script prints the first differing offset and the section it falls in, and exits with status 1

### Requirement: Agreement on test inputs
For the example programs of the linker's tests, stage 0 and the linker built from the sources SHALL write the same bytes. For the committed objects of `link/tests/fixtures`, the linker SHALL write the committed images.

#### Scenario: Same image
- **WHEN** the tests link the hello program with both linkers
- **THEN** the two images are byte-identical
