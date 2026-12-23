# furca-dwarf-emission Specification

## Purpose

The DWARF debug information that the Furca compiler written in Furca puts into debug objects.

## Requirements

### Requirement: DWARF in debug objects
In a debug build, the Furca compiler SHALL write the DWARF of base §8 into the object:
- DWARF version 5 in the 32-bit format, with one compilation unit per module;
- 4-byte addresses in 32-bit ELF files and 8-byte addresses in 64-bit ones;
- relocations in `.rela.debug_*` for addresses and tags, against the symbols that the object has without DWARF;
- strings inline, in `DW_FORM_string`, and no `.debug_str`;
- location and range lists reached through `DW_FORM_loclistx` and `DW_FORM_rnglistx`;
- the offsets from one DWARF section into another written for the object alone: the `debug_abbrev_offset` of the unit header, `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base` as the first attributes of the unit's DIE, in that order and in `DW_FORM_sec_offset`, and the CIE pointers of `.debug_frame`.

A release build, and a debug build with `--no-dwarf`, SHALL have no `.debug_*` section.

#### Scenario: Debug object
- **WHEN** `examples/hello.furca` is compiled for `os` in the debug profile
- **THEN** the object has `.debug_info`, `.debug_abbrev`, `.debug_line`, `.debug_rnglists`, `.debug_loclists` and `.debug_frame`, with the relocation sections of those that hold addresses or tags, and no `.debug_str`

#### Scenario: Release object
- **WHEN** the same module is compiled for release
- **THEN** the object has no `.debug_*` section

### Requirement: DWARF only adds
The DWARF SHALL change nothing else in the object:
- its sections come after all other sections in the section table;
- their names come after all other names in `.shstrtab`;
- it adds no symbols.

An object with DWARF and the same object compiled with `--no-dwarf` SHALL differ only in the DWARF sections, their names, and the header fields that count and place sections.

#### Scenario: Compare with and without DWARF
- **WHEN** a corpus module is compiled in the debug profile with and without `--no-dwarf`
- **THEN** the comparison tool finds every other section, every symbol and every relocation of other sections identical

### Requirement: Line table
The line table SHALL follow base §8.3:
- one sequence per section of code;
- `minimum_instruction_length` Q and `default_is_stmt` false;
- a file entry with the package-relative path, its MD5 and the source text in `DW_LNCT_LLVM_source`;
- a row for every instruction, with the line and column of the start of its source range, and `DW_LNE_UFORK_set_extent` with the range's length in code points;
- `is_stmt` at the first instruction of each statement, and `prologue_end` after the dispatch of each body;
- the position of the declaration, without `is_stmt`, for generated code.

#### Scenario: Rows agree with the IR JSON
- **WHEN** a corpus module is compiled in the debug profile
- **THEN** for every instruction, the line, column and extent of its row equal the `debug` range that the Swift compiler's IR JSON gives the same instruction

#### Scenario: No absolute path
- **WHEN** a module is compiled from an absolute input path
- **THEN** no absolute path occurs in the DWARF

### Requirement: Declarations
The compilation unit SHALL describe the module's declarations as base §8.4 lists them:
- the compilation unit with `DW_AT_name`, `DW_AT_producer`, `DW_LANG_UFORK_furca`, `DW_AT_low_pc` 0 and `DW_AT_ranges`;
- subprograms for functions, lambdas, handlers, `boot`, `test` and the continuations of `await`, with their calling conventions;
- class types for actors and other behaviours, with their fields, conformances and handlers;
- structure types for records and enum cases;
- interface types for protocols and private tags, with `DW_AT_UFORK_tag`;
- constants, parameters and variables, with `DW_AT_UFORK_type` in Furca syntax.

#### Scenario: Golden compilation unit
- **WHEN** `examples/hello.furca` of base §10.1 is compiled for debugging
- **THEN** the dump of its compilation unit matches base §10.3

### Requirement: Variable locations
Variables SHALL have the locations of base §8.5:
- `DW_OP_fbreg −(1 + s)` for a value in slot *s*, also for a captured variable, which the code first unpacks onto the stack;
- `DW_OP_reg2` for the message as a whole;
- `DW_OP_breg2 0` and `DW_OP_UFORK_nth` for handler parameters, and `DW_OP_breg4 0` and `DW_OP_UFORK_nth` for actor fields;
- a location list in `.debug_loclists` for a variable that moves;
- `DW_AT_const_value` for a folded value.

#### Scenario: Variable that moves
- **WHEN** the `debug` variable of base §10.1 lives in slot 0 and then in slot 1
- **THEN** it has a location list with `DW_OP_fbreg -1` and `DW_OP_fbreg -2` for the two ranges, as base §10.3 shows

### Requirement: Frames
`.debug_frame` SHALL describe every body as base §8.6 does:
- CIEs with version 4, `code_alignment_factor` Q, `data_alignment_factor` −1 and return address register 0;
- `DW_CFA_undefined` 0 for frames started by a message or a reply;
- `DW_CFA_offset` for call frames;
- `DW_CFA_def_cfa_offset` wherever the stack depth changes.

#### Scenario: Frames follow the depths
- **WHEN** a corpus module is compiled for debugging
- **THEN** at every instruction, the CFA offset that `.debug_frame` gives equals the instruction's depth in the IR

### Requirement: Fault entries
Each site of a generated abort SHALL have a `DW_TAG_UFORK_fault` inside its subprogram, with:
- `DW_AT_low_pc` at the site;
- `DW_AT_UFORK_fault_kind`;
- `DW_AT_name` holding the source text of what failed (base §8.7).

#### Scenario: Failed pattern
- **WHEN** `let debug is Actor = caps[debug_key]` is compiled for debugging
- **THEN** a fault entry of kind 1 at its site names `debug is Actor`

### Requirement: Readable by generic tools
Debug images and debug shared objects linked from the corpus SHALL be read by `llvm-dwarfdump --verify`, `llvm-dwarfdump --all` and `llvm-readelf --all`. The only warnings allowed SHALL be those about the vendor codes of base §8.2.

#### Scenario: Verify a linked image
- **WHEN** a debug image of a corpus program is checked with `llvm-dwarfdump --verify`
- **THEN** it reports no error, and no warning other than those about uFork vendor codes
