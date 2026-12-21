## ADDED Requirements

### Requirement: Dynamic programs and libraries
With `kind program` or `kind library`, the linker SHALL write a shared object as addendum A specifies, for the targets `rust` (32-bit) and `os` (64-bit), and SHALL refuse `js` and `fpga`, whose words do not fit `DT_RELR`. A program SHALL have `DF_1_PIE` and the entry of its root's `boot`. A library SHALL have a `DT_SONAME` equal to the name of its output file without `.so`.

#### Scenario: Program for os
- **WHEN** the hello program is linked with `kind program`, `target os` and `devices 0`
- **THEN** `furca-emu run` loads it in operating-system mode and it prints `#hello`

#### Scenario: Library for fpga
- **WHEN** a request has `kind library` and `target fpga`
- **THEN** the linker reports that shared objects need 32-bit or 64-bit words

### Requirement: Linking against libraries
For each `library PATH`, the linker SHALL read the shared object's `.furca.modules` and stop collecting at the modules it defines. It SHALL record the library as a `DT_NEEDED` entry, record each imported module in `.furca.needed` with its library index and the interface hash the importer recorded, and check that hash against the library's. References to symbols of a library SHALL become undefined dynamic symbols, except absolute symbols, whose words the linker writes directly.

#### Scenario: Program using a library
- **WHEN** the protocol user is linked against `examples.cell.so`
- **THEN** the program has `DT_NEEDED examples.cell`, a `.furca.needed` entry for `examples.cell`, and none of the library's quads; loaded with the library, it gets the tags that the library placed

#### Scenario: Stale interface
- **WHEN** the library exports another interface of `examples.cell` than the user was compiled against
- **THEN** the linker reports the mismatch and writes nothing

### Requirement: Shared-object garbage collection
The roots of garbage collection SHALL be the `boot` of the root module for a program, and every export of the listed modules for a library. Unreferenced sections SHALL be dropped as for images.

#### Scenario: Library keeps exports
- **WHEN** a library module exports `f` and `g`, and no module of the library calls `g`
- **THEN** the library keeps `g`

#### Scenario: Private helper dropped
- **WHEN** a private function of a library module is called by nothing kept
- **THEN** the library does not contain it

### Requirement: Shared-object contents
The linker SHALL lay out the ROM from address 0 without reserved quads or entry quad. It SHALL:
- turn references into the file's own ROM into relative relocations, written to `.relr.dyn` where the addend is 0, and to `.rela.dyn` otherwise;
- turn references to atoms, library symbols and tag blocks into `.rela.dyn` entries;
- drop atom groups, replacing them with undefined `STT_UFORK_ATOM` symbols;
- leave tag blocks to the loader.

It SHALL write the two `PT_LOAD` segments, `PT_DYNAMIC`, `.dynsym`, `.furca.modules`, `.furca.needed`, the interfaces of the defined modules and the notes. The dynamic symbols, interfaces and Furca tables SHALL be the same in debug and release builds.

#### Scenario: Golden program
- **WHEN** the objects of the hello program are linked with `kind program` for `os`
- **THEN** the file matches addendum §12: `.relr.dyn` holds 0x18 and 0x0000811101991111, and there are two `R_UFORK_VALUE64` relocations for `#hello` and `#pattern`

#### Scenario: Release library
- **WHEN** a library is linked in both profiles
- **THEN** the two files differ only in `.symtab` and `.strtab`
