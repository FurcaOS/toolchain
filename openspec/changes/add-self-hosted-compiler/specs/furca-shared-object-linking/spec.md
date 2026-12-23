## MODIFIED Requirements

### Requirement: Shared-object contents
The linker SHALL lay out the ROM from address 0 without reserved quads or entry quad. It SHALL:
- turn references into the file's own ROM into relative relocations in `.relr.dyn`, with the ROM pointer relative to 0, addend included, in the word (addendum §7: the linker writes no relative relocation into `.rela.dyn`);
- turn references to atoms, library symbols and tag blocks into `.rela.dyn` entries;
- drop atom groups, replacing them with undefined `STT_UFORK_ATOM` symbols;
- leave tag blocks to the loader.

It SHALL write the two `PT_LOAD` segments, `PT_DYNAMIC`, `.dynsym`, `.furca.modules`, `.furca.needed`, the interfaces of the defined modules and the notes. The dynamic symbols, interfaces and Furca tables SHALL be the same in debug and release builds.

#### Scenario: Golden program
- **WHEN** the objects of the hello program are linked with `kind program` for `os`
- **THEN** the file matches addendum §12: `.relr.dyn` holds 0x18 and 0x0000811101991111, and there are two `R_UFORK_VALUE64` relocations for `#hello` and `#pattern`

#### Scenario: Golden program with 32-bit words
- **WHEN** the same objects, built for 32-bit words, are linked with `kind program` for `rust`
- **THEN** the file has 0xd0 bytes of ROM, `R_UFORK_VALUE32` relocations at 0x88 and 0xc4, and the `.relr.dyn` entries 0x0000000c, 0x01991111 and 0x00010223

#### Scenario: Release library
- **WHEN** a library is linked in both profiles
- **THEN** their loadable segments are the same, and the files differ only in `.symtab` and `.strtab`, the DWARF sections, the profile in the target note with the build id that covers it, and the section names of `.shstrtab`

## ADDED Requirements

### Requirement: Debug information in shared objects
In a debug build, the linker SHALL write the relocated DWARF of the kept sections into the shared object as addendum §11.3 specifies:
- addresses relative to 0;
- `DW_AT_UFORK_tag` holding the position of the tag in its block;
- `DW_AT_linkage_name` with the name of the block's symbol on the block's `DW_TAG_interface_type`, also for blocks fixed by `at`;
- tombstones for dropped sections, as in images.

#### Scenario: Library with a protocol
- **WHEN** `examples.cell`, compiled by the Furca compiler for debugging, is linked as a debug library
- **THEN** the interface type of `Cell` has `DW_AT_linkage_name` `examples.cell::Cell#tags`, its members have the tags 0 and 1, and `llvm-dwarfdump --verify` reads the file
