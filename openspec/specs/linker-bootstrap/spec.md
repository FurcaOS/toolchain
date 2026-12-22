# linker-bootstrap Specification

## Purpose

The stage-0 linker in Swift, the bootstrap of the Furca linker to a fixed point, and the agreement of the two linkers on their test inputs.

## Requirements

### Requirement: Stage-0 linker
The compiler package SHALL contain a stage-0 linker, written in Swift on `UForkELF`, that links static 64-bit images as base §6 and §7 specify, with garbage collection and with `.symtab` in debug builds. It SHALL produce the same bytes that the Furca linker produces for the same request. It SHALL serve only to link the Furca linker the first time, and as a reference in tests; it SHALL NOT write shared objects or images for other word formats.

#### Scenario: Linking the linker
- **WHEN** the linker's modules are compiled for `os` and linked with `furca link`
- **THEN** the result is a static image that `furca-emu run` accepts

#### Scenario: Other targets refused
- **WHEN** `furca link` gets a request with `target js` or `kind library`
- **THEN** it reports that stage 0 links static `os` images only, and exits with status 2

### Requirement: Fixed point
The image of the Furca linker that the stage-0 linker writes (stage 1) and the image that stage 1 writes when it links its own objects (stage 2) SHALL be byte-identical. A build script in `link/` SHALL run the bootstrap: compile, stage-0 link, stage-1 link, compare.

#### Scenario: Bootstrap
- **WHEN** `link/bootstrap.sh` runs from a clean tree
- **THEN** it builds stage 1 and stage 2, reports that they are identical, and exits with status 0

#### Scenario: Divergence
- **WHEN** stage 1 and stage 2 differ
- **THEN** the script prints the first differing offset and the section it falls in, and exits with status 1

### Requirement: Agreement on test inputs
For each static 64-bit image of the linker's tests, the stage-0 linker and the Furca linker SHALL write the same bytes.

#### Scenario: Same image
- **WHEN** the tests link the hello program with both linkers
- **THEN** the two images are byte-identical
