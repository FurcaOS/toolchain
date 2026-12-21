# ufork-elf-reading Specification

## Purpose

Reading 64-bit uFork ELF files: headers, segments, notes, symbols and the dynamic section, for the emulator's loaders and its `info` command.

## Requirements

### Requirement: Safe reading of untrusted files
The ELF reader SHALL take a file as a read-only byte span and SHALL return either the parsed file or a `LoadError` that names the failed check and the file offset it concerns. It SHALL check every offset, size and count against the span before reading, and SHALL NOT read outside the span, crash, or run into undefined behaviour for any input.

#### Scenario: Truncated file
- **WHEN** a valid image is cut off in the middle of its program header table
- **THEN** the reader returns a `LoadError` that names the program header table and the offset where the file ends

#### Scenario: Size overflow
- **WHEN** a program header has a `p_offset` and `p_filesz` whose sum overflows 64 bits
- **THEN** the reader returns a `LoadError` and reads nothing at that offset

### Requirement: ELF header
The reader SHALL accept only files with `ELFCLASS64`, `ELFDATA2LSB`, `EV_CURRENT`, `e_machine` `EM_UFORK` 0x5546, `e_flags` 0, and `e_type` `ET_EXEC` or `ET_DYN`, and SHALL report which field differs otherwise.

#### Scenario: 32-bit file
- **WHEN** the reader is given a file with `ELFCLASS32`
- **THEN** it returns a `LoadError` stating that only 64-bit words are supported

#### Scenario: Foreign machine
- **WHEN** `e_machine` is 0xB7 (AArch64)
- **THEN** it returns a `LoadError` naming `e_machine`, the value found and 0x5546

#### Scenario: Relocatable object
- **WHEN** `e_type` is `ET_REL`
- **THEN** it returns a `LoadError` stating that objects must be linked first

### Requirement: Words in host byte order
The reader SHALL convert each 64-bit little-endian word of a ROM segment into a host-order `Word`, on little-endian and big-endian hosts alike, without casting between byte and word pointers.

#### Scenario: Entry quad of the 64-bit image
- **WHEN** the reader converts the 32 bytes of the entry quad of base §10.4, `0B 00 00 00 00 00 00 00  16 00 00 00 00 00 00 80  00 00 00 00 00 00 00 80  11 00 00 00 00 00 00 00`
- **THEN** it yields the words 0x000000000000000B, 0x8000000000000016, 0x8000000000000000 and 0x0000000000000011

### Requirement: Notes
The reader SHALL parse `NT_GNU_BUILD_ID` of the owner `GNU`, and `NT_FURCA_TARGET` and `NT_FURCA_DEVICES` of the owner `Furca` (base §7.3), from the `PT_NOTE` segment, and SHALL report a target or devices note whose descriptor has the wrong size.

#### Scenario: Notes of the hello image
- **WHEN** the reader reads the 64-bit image of base §10.4 built with the debug device
- **THEN** it reports the machine 3, the profile, the ROM capacity, the device keys `[0]` and a 32-byte build id

#### Scenario: Odd devices descriptor
- **WHEN** the descriptor of `NT_FURCA_DEVICES` has 6 bytes
- **THEN** the reader returns a `LoadError` naming the devices note

### Requirement: Dynamic section and Furca tables
For `ET_DYN` files, the reader SHALL parse the program headers of addendum §4.1, the dynamic section of addendum §5, `.dynsym` with `.dynstr`, `.rela.dyn`, `.relr.dyn`, `.furca.modules` and `.furca.needed`, finding them through the dynamic section and not through section headers, and SHALL check that each table lies inside the non-executable loadable segment.

#### Scenario: Dynamic section of the example program
- **WHEN** the reader reads the program of addendum §12
- **THEN** it reports `DT_RELASZ` 48, `DT_RELAENT` 24, `DT_RELRSZ` 16, `DT_RELRENT` 8, `DF_1_PIE`, no `DT_NEEDED`, the module `examples.hello`, and the undefined atom symbols `#hello` and `#pattern`

#### Scenario: Table outside its segment
- **WHEN** `DT_RELA` points past the end of the loader-table segment
- **THEN** the reader returns a `LoadError` naming `DT_RELA`

### Requirement: RELR decoding
The reader SHALL decode `DT_RELR` entries as the gABI defines them for 64-bit files: an even entry is an address, and an odd entry is a bitmap of the 63 words that follow the last address.

#### Scenario: Example RELR table
- **WHEN** the reader decodes the entries 0x0000000000000018 and 0x0000811101991111
- **THEN** it yields the 13 offsets 0x18, 0x38, 0x58, 0x78, 0x98, 0xb0, 0xb8, 0xd0, 0xd8, 0x118, 0x138, 0x158 and 0x190, in this order

#### Scenario: Bitmap before any address
- **WHEN** the first entry of `.relr.dyn` is odd
- **THEN** the reader returns a `LoadError` naming `.relr.dyn`

### Requirement: Static symbols
The reader SHALL read `.symtab` with its string table through the section headers when the file has them, and SHALL treat a file without section headers or without `.symtab` as valid.

#### Scenario: Stripped image
- **WHEN** an image has no section header table
- **THEN** the reader parses it and reports no static symbols

### Requirement: Test writer
`ufork_elf` SHALL provide a writer for static images and dynamic objects with 64-bit words, used by tests, whose output the reader accepts and which reproduces the documented layouts byte for byte.

#### Scenario: Golden hello image
- **WHEN** a test writes the 64-bit image of base §10.4
- **THEN** the file has its `PT_LOAD` segment at offset 0xc0 with 0x5a0 bytes, the notes at 0x660, `e_entry` 0x200, and the entry quad and q6 with the bytes that base §10.4 gives
