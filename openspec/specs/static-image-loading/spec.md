# static-image-loading Specification

## Purpose

Checking, validating and booting static 64-bit uFork ELF images, as base §7 and emulator design §5 describe.

## Requirements

### Requirement: Image structure
`load_image` SHALL accept only an `ET_EXEC` file with `e_entry` 0x200, exactly one `PT_LOAD` segment, which has `PF_X`, the address 0, `p_filesz` equal to `p_memsz` and a size that is a multiple of 32 bytes, and exactly one `PT_NOTE` segment.

#### Scenario: Wrong entry
- **WHEN** an image has `e_entry` 0x100, the 32-bit value
- **THEN** loading fails with a `LoadError` naming `e_entry`

#### Scenario: Second loadable segment
- **WHEN** an image has a second `PT_LOAD` segment
- **THEN** loading fails with a `LoadError` naming the segment

#### Scenario: Partial quad
- **WHEN** the `PT_LOAD` segment has 0x5a8 bytes
- **THEN** loading fails, because the size is not a multiple of 32

### Requirement: Target note
`load_image` SHALL require an `NT_FURCA_TARGET` note with the machine 3 (`Os`) and a ROM capacity that the configured maximum ROM meets, and SHALL require the segment to fit the configured ROM.

#### Scenario: Image for another machine
- **WHEN** the target note names the machine 1 (`Rust`)
- **THEN** loading fails with a `LoadError` naming the machine

#### Scenario: Image larger than ROM
- **WHEN** the segment has more quads than `--rom-max`
- **THEN** loading fails with a `LoadError` giving both sizes

### Requirement: Reserved quads
The machine SHALL build ROM quads 0 to 15 itself, as uFork's `vm.md` defines them, and `load_image` SHALL require quads 0 to 15 of the segment to equal them word for word.

#### Scenario: Corrupt reserved quad
- **WHEN** quad 3 of the segment differs from `#t`
- **THEN** loading fails with a `LoadError` naming quad 3

### Requirement: Word validation
Before anything runs, `load_image` SHALL check that every word of the segment is a fixnum or a ROM pointer below the number of quads in the segment, and that quad 16 is an instruction.

#### Scenario: RAM pointer in a file
- **WHEN** a word of the segment has the top bits `0100`
- **THEN** loading fails with a `LoadError` naming the quad and field

#### Scenario: Pointer past the segment
- **WHEN** the Z field of the last quad points one quad past the segment
- **THEN** loading fails with a `LoadError` naming the quad and field

#### Scenario: Entry is not an instruction
- **WHEN** quad 16 has the T field `#pair_t`
- **THEN** loading fails with a `LoadError` naming quad 16

### Requirement: Booting
After a successful load, the machine SHALL boot as uFork's `boot.md` describes: it SHALL create the bootstrap actor `[#actor_t, ^0010, #nil, #?]`, build the boot message as the dictionary of granted device capabilities, and put the bootstrap event, sponsored by the root sponsor, on the event queue.

#### Scenario: Hello world
- **WHEN** the 64-bit image of base §10.4, built with the debug device in its devices note, is loaded and run
- **THEN** the debug device receives `#hello` and the run loop returns `E_OK`

#### Scenario: Missing capability
- **WHEN** the same image is built with an empty devices note, so that it is granted no debug capability, and is run
- **THEN** the transaction aborts with the reason `^001D`, the pair `#pattern,^0017`

### Requirement: One static image per machine
A static image SHALL own the whole ROM: a machine SHALL accept at most one static image, and no dynamic object besides it.

#### Scenario: Second image
- **WHEN** `load_image` is called on a machine that already holds an image
- **THEN** it fails with a `LoadError` and the machine is unchanged
