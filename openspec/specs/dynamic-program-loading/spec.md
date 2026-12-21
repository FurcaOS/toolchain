# dynamic-program-loading Specification

## Purpose

Loading dynamic programs and shared libraries into the emulator in operating-system mode, as addendum A of the object format and emulator design §6 describe.

## Requirements

### Requirement: Operating-system mode
In operating-system mode, the machine SHALL build ROM quads 0 to 15 itself and SHALL load one or more dynamic programs, each an `ET_DYN` file with `DF_1_PIE`, with the libraries they need, and start them in the order given. A library SHALL be found by its `DT_NEEDED` name as `<name>.so` in the library directories, in order.

#### Scenario: Library on the search path
- **WHEN** a program needs `examples.cell` and the second of two library directories holds `examples.cell.so`
- **THEN** the loader loads that file before the program

#### Scenario: Library not found
- **WHEN** no library directory holds the needed file
- **THEN** loading fails with a `LoadError` that names the library and the searched directories

#### Scenario: Library given as program
- **WHEN** a file without `DF_1_PIE` is given as a program
- **THEN** loading fails with a `LoadError` stating that the file is a library

### Requirement: Header and segment checks
The loader SHALL check a dynamic file as the static loader checks the ELF header, but with `ET_DYN` and any `e_entry` below the ROM segment's size, SHALL require the program headers of addendum §4.1, and SHALL check the target note and, for a program, that every device of `NT_FURCA_DEVICES` is installed.

#### Scenario: Entry outside ROM
- **WHEN** a program's `e_entry` is at or past the end of its ROM segment
- **THEN** loading fails with a `LoadError` naming `e_entry`

### Requirement: Loading once
The loader SHALL load a file whose build id is already loaded no second time, SHALL load libraries depth first before the files that need them, and SHALL reject a cycle of libraries.

#### Scenario: Shared library
- **WHEN** two programs both need `examples.cell`
- **THEN** the library is loaded once and both programs relocate against the same base

#### Scenario: Library cycle
- **WHEN** library `a` needs `b` and `b` needs `a`
- **THEN** loading fails with a `LoadError` that names the cycle `a -> b -> a`

### Requirement: Modules and interfaces
The loader SHALL reject a file that defines a module already in the machine from another file, and SHALL require each entry of `.furca.needed` to match an exported module of the named library with the same interface hash.

#### Scenario: Duplicate module
- **WHEN** a library defines `examples.cell` and another loaded file already defines it
- **THEN** loading fails with a `LoadError` naming the module and both files

#### Scenario: Stale interface
- **WHEN** a program was linked against an interface hash of `examples.cell` that differs from the loaded library's
- **THEN** loading fails with a `LoadError` naming the module

### Requirement: ROM allocation
The loader SHALL allocate the base *B* of each file as the lowest free range of ROM, at or above quad 16, that holds its ROM segment, and SHALL fail when no range is large enough within the configured maximum.

#### Scenario: ROM exhausted
- **WHEN** the free ROM is smaller than the program's segment
- **THEN** loading fails with a `LoadError` giving the needed and the largest free size

### Requirement: Tag blocks
The loader SHALL place each tag block of a file as addendum §6.2 defines: a fixed block at its own base, which MUST NOT overlap a placed block, and a placed block at the lowest free base at or above 2^29.

#### Scenario: Placed tags of a library
- **WHEN** a library with one protocol of three members is the first file with a placed block
- **THEN** its block gets the base 2^29, and a program that uses the protocol gets the tags 2^29 to 2^29 + 2 through its `R_UFORK_TAG64` relocations

#### Scenario: Overlapping fixed block
- **WHEN** a fixed block overlaps a block already in the machine
- **THEN** loading fails with a `LoadError` naming both blocks

### Requirement: Atoms
The loader SHALL keep one atom per name for the whole machine, and SHALL make each atom that a file needs and the machine lacks in ROM, in the 64-bit form of base §5.4: `[#:symbol_t, name, #?, #?]` followed by one `[#pair_t, code point, next, #?]` per code point, making `#:symbol_t` first if the machine lacks it.

#### Scenario: Existing atom reused
- **WHEN** a program needs `#hello` and the machine already has `#hello`
- **THEN** its relocations resolve to the existing atom and no quad is made for it

### Requirement: Relocation
The loader SHALL apply `.relr.dyn`, adding *B* to each word it names, and then `.rela.dyn` with `R_UFORK_RELATIVE64`, `R_UFORK_VALUE64` and `R_UFORK_TAG64` as addendum §7 defines them, resolving undefined symbols against the symbols of the machine. It SHALL reject any other relocation type, an undefined symbol that nothing defines, a `STT_UFORK_TAGS` symbol that is not a tag block, and an atom symbol that is not an atom.

#### Scenario: Example program
- **WHEN** the program of addendum §12 is loaded at *B* = `^1000`, with `#hello` already at `^0420`
- **THEN** `#pattern` is made at `^100D`, and ROM holds `[#instr_t, msg, +0, ^1001]` at `^1000`, `[#instr_t, push, ^100C, ^1007]` at `^1006`, `[#instr_t, push, ^0420, ^1009]` at `^1008` and `[#pair_t, ^100D, ^1006, #?]` at `^100C`

#### Scenario: Unsupported relocation
- **WHEN** `.rela.dyn` holds an `R_UFORK_VALUE32`
- **THEN** loading fails with a `LoadError` naming the type and offset

#### Scenario: Undefined symbol
- **WHEN** a program imports `examples.cell::Cell` and no loaded file exports it
- **THEN** loading fails with a `LoadError` naming the symbol

### Requirement: Validation after relocation
After relocation, the loader SHALL check that every word of the file's range is a fixnum or a ROM pointer into loaded ROM.

#### Scenario: Dangling pointer
- **WHEN** a relocated word points into a free range of ROM
- **THEN** loading fails with a `LoadError` naming the quad and field

### Requirement: All or nothing
A call that loads a program SHALL either load the program and every library it loaded, or leave the machine as it was: ROM ranges, atoms, tag blocks, symbols, modules and load-map entries made by a failed call SHALL be removed.

#### Scenario: Failure in the last step
- **WHEN** a program needs a new library and its own relocation fails
- **THEN** neither the library nor the program is in the load map, and ROM, atoms and tags are as before the call

### Requirement: Starting a program
After a program and its libraries are loaded, the loader SHALL record them in the load map with name, build id, base, size, tag bases, needed files and modules, and SHALL create the program's bootstrap actor with the behavior *B* + `e_entry` / 32 and send it the dictionary of its granted devices, sponsored by the root sponsor.

#### Scenario: Example program runs
- **WHEN** the program of addendum §12, granted the debug device, is run
- **THEN** the debug device receives `#hello`
