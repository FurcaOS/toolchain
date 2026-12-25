# furca-linker Specification

## Purpose

The Furca linker: a uFork program written in Furca that turns the objects of the Furca compiler into static images, following object format §6 and §7, and keeps only the code that the root reaches.

## Requirements

### Requirement: A linker written in Furca
The linker SHALL be a Furca program in `link/`, compiled by the Furca compiler for the target `os` and run as a static image in `furca-emu`. It SHALL get its devices from its boot message: I/O for the link request and messages, blob for byte data, and the file-system device for its inputs and outputs. It SHALL use no host code besides the emulator and its devices.

#### Scenario: Linking in the emulator
- **WHEN** the user runs `furca-emu run link.elf --fs build` with a link request on standard input that names objects under `build/`
- **THEN** the linker writes the image named in the request under `build/` and `furca-emu --fail-on-abort` exits with status 0

#### Scenario: Missing device
- **WHEN** the linker image is run without `--fs`
- **THEN** loading fails, because its devices note lists the file-system device

### Requirement: Link request
The linker SHALL read one link request from standard input. A request is UTF-8 text with one directive per line, `#` starting a comment:
- `output PATH`;
- `kind image|program|library`;
- `target js|rust|fpga|os` and `profile debug|release`;
- `root MODULE`, the module whose `boot` is the root of an image or program;
- `module MODULE`, repeatable, listing the modules of a library;
- `search DIR`, repeatable, where it looks for objects;
- `library PATH`, repeatable, a shared object to link against;
- `devices KEY...`, the device keys for `NT_FURCA_DEVICES`;
- `rom QUADS`, the ROM capacity of the target;
- `map PATH`, optional, where to write the map;
- `end`, the last line: the linker SHALL read standard input up to this line and ignore what follows, because the I/O device does not answer a read at the end of the input. The script `link/furca-link` SHALL append it to the request it is given. The stage-0 linker SHALL accept it and SHALL also accept a request that ends without it.

A missing required directive, an unknown directive, or a malformed value SHALL be reported with its line number, and the linker SHALL write nothing.

#### Scenario: Request ends at `end`
- **WHEN** `link/furca-link` is given a request file without an `end` line
- **THEN** it passes the request with `end` appended, and the linker reads up to that line without waiting for more input

#### Scenario: Minimal request
- **WHEN** the request is `output hello.elf`, `kind image`, `target os`, `root examples.hello` and `search build`
- **THEN** the linker links `build/examples/hello.o` and the objects it imports into `hello.elf`, with the profile `debug` and no devices

#### Scenario: Unknown directive
- **WHEN** line 3 of the request is `entry boot`
- **THEN** the linker reports `request:3: unknown directive 'entry'` and writes nothing

### Requirement: Collecting objects
Starting from the object of the root module, the linker SHALL collect the object of each module that `.furca.imports` names, found as `a/b/c.o` for the module `a.b.c` in the `search` directories in order, recursively. Every object SHALL have the byte order, class and flags of the target. A cycle of imports SHALL be an error that names the cycle. For each import of a Furca module, the interface hash that the importer recorded SHALL equal the hash in the imported object's `.furca.interface`. A module imported by a src string that is a URL SHALL be collected in the same way. Its object is found under the URL with `://` replaced by `/` and `.o` added, so that `https://ufork.org/lib/dev.asm` is `https/ufork.org/lib/dev.asm.o`. Such a module has no interface, and no hash is compared. A src string that is no URL, or one with an empty part, a part `..` or a character other than letters, digits, `.`, `_`, `-` and `/` after `://`, SHALL be an error that names it. A missing object SHALL be an error that names the module, its importer and the path that was looked for. When the missing object is that of a module imported by its URL, it SHALL be an error only if a section that the image keeps refers to one of the module's symbols.

#### Scenario: Import by src string
- **WHEN** the root module imports `https://ufork.org/lib/list.asm`, and a search directory holds `https/ufork.org/lib/list.asm.o` and the objects that this one imports
- **THEN** the linker links them, and the image runs

#### Scenario: Import by src string without an object
- **WHEN** the `boot` of the root module uses a name that it imports from `https://ufork.org/lib/dev.asm`, and no search directory has its object
- **THEN** the linker reports that there is no object `https/ufork.org/lib/dev.asm.o` for `https://ufork.org/lib/dev.asm`, and writes nothing

#### Scenario: Missing object that nothing needs
- **WHEN** a program for `fpga` uses `len` of `https://ufork.org/lib/list.asm`, whose demo imports `https://ufork.org/lib/dev.asm`, and there is no object of `dev.asm` for `fpga`
- **THEN** the linker writes the image

#### Scenario: Src string that leaves the search directory
- **WHEN** a module imports `https://ufork.org/../../secret.asm`
- **THEN** the linker reports the string, and reads no file for it

#### Scenario: Object for another target
- **WHEN** one imported object was compiled for `js` and the target is `os`
- **THEN** the linker reports the object and both word formats

#### Scenario: Out-of-date importer
- **WHEN** `examples.cell` was recompiled with a changed interface after `examples.user` was compiled against it
- **THEN** the linker reports that `examples.user` is out of date with respect to `examples.cell`

#### Scenario: Import cycle
- **WHEN** `a` imports `b` and `b` imports `a`
- **THEN** the linker reports `import cycle: a -> b -> a`

### Requirement: Resolving symbols
Every undefined symbol SHALL resolve to a global definition, including hidden ones, and every alias SHALL take the value of its target. Two global definitions of one name SHALL be an error naming both objects. Of COMDAT groups with the same signature, the linker SHALL keep the copy of the first object in layout order and discard the others.

#### Scenario: Undefined symbol
- **WHEN** an object refers to `examples.cell::Cell` and no collected object defines it
- **THEN** the linker reports the undefined symbol and the objects that refer to it

#### Scenario: One copy of an atom
- **WHEN** two modules both use `#hello`
- **THEN** the image holds one `#hello` atom, and both modules' references point to it

### Requirement: Placing tags
The linker SHALL keep the bases of fixed tag blocks and report fixed blocks that overlap. It SHALL place the other blocks in the order of their symbols' names, each at the lowest base from 0 at which it overlaps no block placed before. It SHALL place the blocks of all collected objects before it drops anything, so that the debug and release images of a program use the same tags.

#### Scenario: Placed after fixed
- **WHEN** a fixed block holds the tags 0 to 3 and a placed block needs 2 tags
- **THEN** the placed block gets the base 4

### Requirement: Keeping only reachable code
The linker SHALL keep the section that defines the root and, repeatedly, every section that a relocation of a kept section refers to, and SHALL drop all other sections, in both profiles. Absolute symbols and tag blocks SHALL keep nothing. A module whose sections are all dropped SHALL leave nothing in the image.

#### Scenario: Unused function dropped
- **WHEN** a module exports the functions `used` and `unused`, and `boot` calls only `used`
- **THEN** the image holds the quads of `used` and none of `unused`, and in a debug image `.symtab` has no `unused`

#### Scenario: Module used for constants only
- **WHEN** a program imports only `debug_key` from a module of constants
- **THEN** no section of that module is in the image, and the word `debug_key` is written directly

#### Scenario: Unused handler is kept
- **WHEN** a reachable actor has a handler that is never called
- **THEN** the handler stays, because it is in the actor's section

### Requirement: Map
With `map PATH`, the linker SHALL write a text map listing:
- each kept section with its module, its address in ROM, its size in quads, and the kept section that first referred to it;
- each dropped section with its module and size;
- the placed tag blocks with their bases.

#### Scenario: Why a section is kept
- **WHEN** `boot` calls `used`
- **THEN** the map lists `used` as kept, referred to by `boot`, and `unused` as dropped

### Requirement: Layout and relocation
The ROM of an image SHALL start with the reserved quads 0 to 15 and the entry quad `[#instr_t, dup, +0, root]` at quad 16. The kept sections SHALL follow in depth-first post-order of the imports from the root module, in the order of `.furca.imports`, each object's sections in the order of its section headers. The linker SHALL apply the relocations of the kept sections as base §4.2 specifies, with their range checks.

#### Scenario: Golden image
- **WHEN** the linker links the object of base §10.2 for `os`
- **THEN** the image is byte for byte the image of base §10.4, 45 quads with the segment at 0xc0 and `e_entry` 0x200

#### Scenario: Value out of range
- **WHEN** a tag value does not fit the fixnums of a 16-bit target
- **THEN** the linker reports the relocation, its section and the value

### Requirement: Checks
Before writing, the linker SHALL check:
- the T field of every quad of a custom type is a type;
- each such quad has the fields of its type's arity;
- the data that instructions walk contain no cycles;
- each constant with a type in an import has that type;
- each name from a module in another language that an import gives a function type is an instruction;
- the image fits the ROM capacity of the request.

#### Scenario: Image too large
- **WHEN** the image needs 300 quads and the request says `rom 256`
- **THEN** the linker reports both sizes and writes nothing

#### Scenario: Procedure that is a number
- **WHEN** a module imports `{ timer_key: fn() -> Any }` from `"https://ufork.org/lib/dev.asm"`, and `boot` calls it
- **THEN** the linker reports that `timer_key` of `https://ufork.org/lib/dev.asm` is not code, and writes nothing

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

### Requirement: Errors and reproducibility
The linker SHALL report each error as a line `furca-link: ` followed by the message, through the I/O device, write no output file after an error, and end with an abort whose reason is the atom `#link_failed`, so that `furca-emu --fail-on-abort` exits with status 4. The same request and inputs SHALL give the same bytes.

#### Scenario: Two runs
- **WHEN** the same request is linked twice
- **THEN** the two images are byte-identical

#### Scenario: Error exit
- **WHEN** a symbol is undefined
- **THEN** the output shows one `furca-link:` line per undefined symbol, no output file is written, and `furca-emu --fail-on-abort` exits with status 4

### Requirement: Debug information in images
In a debug build, the linker SHALL relocate the DWARF sections of the objects into the image (base §6 steps 7 and 9). It SHALL:
- concatenate each `.debug_*` section across the objects in layout order;
- apply the relocations of `.rela.debug_*` against the image's addresses and tags;
- rebase the offsets between DWARF sections, which each object writes as if its part began the section: the `debug_abbrev_offset` of each unit, the leading `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base` of each unit's DIE, and the CIE pointer of each FDE in `.debug_frame`;
- write the tombstone, all bits set in the width of the field, in place of an address of a dropped section.

Objects without DWARF, such as those of `--no-dwarf` or of release builds, SHALL contribute nothing.

#### Scenario: Debug image of hello
- **WHEN** the debug object of `examples/hello` from the Furca compiler is linked into a debug image for `os`
- **THEN** the DWARF of base §10.3 refers to the addresses of `examples.hello::boot` in `.rom`, and `llvm-dwarfdump --verify` reads the image

#### Scenario: Dropped section
- **WHEN** a module defines a function that nothing reaches
- **THEN** the subprogram of that function in the image has the tombstone as its `DW_AT_low_pc`, and its line-table sequence starts at the tombstone

#### Scenario: Objects without DWARF
- **WHEN** a debug image is linked from objects that have no DWARF
- **THEN** the image has no `.debug_*` section and is otherwise as before
