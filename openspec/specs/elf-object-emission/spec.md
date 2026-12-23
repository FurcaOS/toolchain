# elf-object-emission Specification

## Purpose

Writing Furca objects in the ELF format of the object format specification, §3 to §5.

## Requirements

### Requirement: ELF header and word formats
The compiler SHALL write relocatable objects (`ET_REL`) with the ELF header of object format §3.1 for the word format of the target: `ELFCLASS32` and `ELFDATA2MSB` with `EF_UFORK_WORD16` for 16-bit words, `ELFCLASS32` and `ELFDATA2LSB` for 32-bit words, `ELFCLASS64` and `ELFDATA2LSB` for 64-bit words, always with `e_machine` 0x5546.

#### Scenario: Target decides the format
- **WHEN** a module is compiled for the targets `Fpga`, `Rust` and `Os`
- **THEN** the three objects have 16-bit big-endian, 32-bit little-endian and 64-bit little-endian words, and `readelf -h` accepts each

### Requirement: Quads and relocations
The compiler SHALL encode quads as object format §3.2 and §4.1 define them, write fixnums and pointers to the reserved quads directly, and fill every other word through a relocation of object format §4.2 (`R_UFORK_VALUE*` and `R_UFORK_TAG*` of the word width) with the word in the section set to 0.

#### Scenario: Relocations of the example
- **WHEN** the module of object format §10.1 is compiled for a 32-bit target
- **THEN** `.text.boot` has the quads q0 to q11 and the 14 `R_UFORK_VALUE32` relocations of object format §10.2, and `.rodata.boot` the reason with its 2 relocations

### Requirement: Sections and symbols
The compiler SHALL write the sections of object format §5.1, one `.text` and one `.rodata` section per top-level declaration as needed, and the symbols of object format §5.2: global symbols for exports, absolute symbols for fixnum and reserved-quad exports, undefined symbols for imports, local symbols for private declarations in debug builds only, and hidden exports with `STV_HIDDEN`.

#### Scenario: Release object
- **WHEN** a module with a private function is compiled for release
- **THEN** the object has no local symbol for that function

### Requirement: Tag blocks and atoms
The compiler SHALL write tag blocks as `STT_UFORK_TAGS` symbols (object format §5.3) and each atom, and the type `symbol_t`, as a COMDAT group with a weak symbol (object format §5.4).

#### Scenario: Atom group
- **WHEN** a module uses `#hello`
- **THEN** the object has a group with signature `#hello`, holding `.rodata.#hello` with the atom and the 5 pairs of its name, and `.rela.rodata.#hello`

### Requirement: Module note, imports and interface
The compiler SHALL write the module note (object format §5.5), the `.furca.imports` section with the imported modules, their interface hashes, typed names and aliases (§5.6), and the `.furca.interface` section with the interface text, hidden names, origins and hash (§5.7).

#### Scenario: Stable interface hash
- **WHEN** the body of a private function changes and the module is compiled again
- **THEN** the interface hash is unchanged

#### Scenario: Changed interface hash
- **WHEN** the signature of an exported function changes
- **THEN** the interface hash changes

### Requirement: Reproducible objects
The compiler SHALL write objects with no time stamps and no absolute paths, and with sections and symbols in a fixed order, so that the same inputs give the same bytes (object format §9).

#### Scenario: Two builds
- **WHEN** a module is compiled twice, in different directories
- **THEN** both objects are byte for byte the same

### Requirement: No debug information yet
Objects written by the Swift compiler SHALL contain no DWARF sections; its debug builds SHALL differ from release builds only in their local symbols and the profile in the module note. The Furca compiler writes DWARF into debug objects (`furca-dwarf-emission`), and with `--no-dwarf` writes the same objects as the Swift compiler.

#### Scenario: Debug build
- **WHEN** a module is compiled by the Swift compiler for the debug profile
- **THEN** the object has local symbols for private declarations, the module note says debug, and there is no `.debug_*` section

#### Scenario: Debug build of the Furca compiler without DWARF
- **WHEN** the same module is compiled by the Furca compiler for the debug profile with `--no-dwarf`
- **THEN** the object is byte-identical to the Swift compiler's
