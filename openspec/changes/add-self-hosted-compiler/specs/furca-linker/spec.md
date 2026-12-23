## MODIFIED Requirements

### Requirement: Writing images
The linker SHALL write an image as base §7 specifies:
- a `PT_LOAD` segment and the `.rom` section covering it;
- a `PT_NOTE` with `.note.gnu.build-id`, whose SHA-256 build id it computes, and `.note.furca`, holding `NT_FURCA_TARGET` and `NT_FURCA_DEVICES`;
- in a debug build, `.symtab` and `.strtab` with the kept symbols at their ROM addresses, and the relocated DWARF of the kept sections;
- in a release build, no symbol table and no DWARF.

#### Scenario: Image runs
- **WHEN** the hello program is compiled for `os`, linked as a debug image with `devices 0`, and run with `furca-emu run`
- **THEN** it prints `#hello`, and an abort is reported with its symbol, as the emulator's abort report describes

#### Scenario: Build id
- **WHEN** the debug and the release image of the same objects are linked
- **THEN** their segments are identical, and their build ids differ only because the target note, which the digest covers (base §7.3), records the profile; removing `.symtab`, `.strtab` and the DWARF sections from the debug image leaves its build id valid, since neither enters the digest

## ADDED Requirements

### Requirement: Debug information in images
In a debug build, the linker SHALL relocate the DWARF sections of the objects into the image (base §6 steps 7 and 9). It SHALL:
- concatenate each `.debug_*` section across the objects in layout order;
- apply the relocations of `.rela.debug_*` against the image's addresses and tags;
- rebase the offsets between DWARF sections, which each object writes as if its part began the section: the `debug_abbrev_offset` of each unit, the leading `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base` of each unit's DIE, and the CIE pointer of each FDE in `.debug_frame`;
- write the tombstone, all bits set in the width of the field, in place of an address of a dropped section.

Objects without DWARF, such as those of the Swift compiler or of release builds, SHALL contribute nothing.

#### Scenario: Debug image of hello
- **WHEN** the debug object of `examples/hello` from the Furca compiler is linked into a debug image for `os`
- **THEN** the DWARF of base §10.3 refers to the addresses of `examples.hello::boot` in `.rom`, and `llvm-dwarfdump --verify` reads the image

#### Scenario: Dropped section
- **WHEN** a module defines a function that nothing reaches
- **THEN** the subprogram of that function in the image has the tombstone as its `DW_AT_low_pc`, and its line-table sequence starts at the tombstone

#### Scenario: Objects without DWARF
- **WHEN** a debug image is linked from objects that have no DWARF
- **THEN** the image has no `.debug_*` section and is otherwise as before
