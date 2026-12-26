# Furca object format

Status: draft 1.7 (2026-12-24). Draft 1.2 resolved the gaps that the first compiler found; draft 1.3 adds the encodings of RAM pointers and capabilities, which the emulator needs (§4.1, §11); draft 1.4 names the linker's implementations and records what implementing them made precise (§6, §11); draft 1.5 does the same for the debug information, which the Furca compiler writes (§6, §8, §10.3, §11); draft 1.6 adds the objects of modules that are imported by their URL (§5.8, §6, §11); draft 1.7 adds the constructors of actors with fields, the private declarations that constants and signatures use, and inferred return types (§5.2, §5.7, §11). Written against the uFork sources and documentation at commit `9401339` (2026-12-09) of <https://github.com/organix/uFork>, draft 1.2 of the [Furca grammar](grammar.md), the [ELF specification][elf] of the System V gABI and version 5 of [DWARF][dwarf].

This document defines the files that the Furca toolchain writes: the object file that the compiler makes from one module, and the image that the linker makes from the objects of a program and that a uFork virtual machine boots. Both are ELF files, and their debug information is DWARF. The document specifies what is particular to uFork: the values in the ELF headers, the encoding of quads, the relocations, the sections and symbols, what the linker does, what DWARF means on a machine of actors and linked stacks, and how debug and release builds differ. How the compiler chooses instructions is out of scope, except for the conventions that the debug information has to describe. §11 records the decisions.

## Contents

1. [Design basis](#1-design-basis)
2. [Overview](#2-overview)
3. [ELF conventions](#3-elf-conventions)
4. [Words and relocations](#4-words-and-relocations)
5. [Object files](#5-object-files)
6. [Linking](#6-linking)
7. [Images](#7-images)
8. [Debug information](#8-debug-information)
9. [Build profiles](#9-build-profiles)
10. [Example](#10-example)
11. [Decisions](#11-decisions)

## 1. Design basis

The Furca compiler translates a module into uFork machine code: quads, most of them instructions, that live in the ROM of the virtual machine (grammar §7). The table lists the uFork facts that shaped the format.

| uFork fact | Consequence for the format |
|---|---|
| A module has imports, definitions and exports. Its references are symbolic, so that the loader can lay out memory as it likes, and each pair, dict, quad, instruction and custom type of a module becomes one ROM quad ([ir.md], [loader.js]). | An object holds the quads of one module in ELF sections, and its references to quads are relocations against symbols (§4, §5). The linker lays out the whole program (§6). |
| A quad has the four fields T, X, Y and Z. A field holds a fixnum, a ROM pointer, a RAM pointer or a capability, told apart by its top bits ([vm.md]). | A quad is four words of the target. The compiler writes fixnums and the pointers to the reserved quads directly, and relocations fill in the pointers to other quads and the tags (§4). |
| The width of a word depends on the target: 32 bits with 31-bit fixnums on the Rust virtual machine, which the JavaScript host runs as WASM, and 16 bits with 15-bit fixnums and 14-bit ROM offsets on the FPGA ([vm.md], [cpu.md]). The type tag is in the top bits of a word whatever its width ([vm.md]), so 64-bit words with 63-bit fixnums follow the same scheme; the virtual machine of an operating system on a native 64-bit host uses them ([addendum A](object-format-dynamic.md)). | Objects are made for the word format of a target, as ELF objects are made for one machine; the compiler knows the target anyway, to check literals (grammar §3.5). The linker checks the range of every value that it fills in, where the playground's conversion to 16 bits truncates silently ([ufork.js]) (§3, §4). |
| Code and constants are immutable and live in ROM. Actors, events and all other mutable data are in RAM and come into being at run time, starting with the bootstrap actor ([vm.md], [boot.md]). | Objects and images hold ROM only, and nothing in them points into RAM. An image has one loadable segment: the ROM (§7). |
| The first 16 quads of ROM hold constants and built-in types, and the quad at `^0010` is the code of the bootstrap actor ([vm.md], [boot.md]). The playground writes there an instruction that continues at the `boot` export of the program ([tools_ui.js]). | The segment starts with the reserved quads, and the linker writes the same entry instruction at `^0010`, whose address is the entry point of the ELF file (§6, §7). |
| The Rust virtual machine has 8K quads of ROM and 4K quads of RAM, the sizes of the FPGA ([core.rs]). | Each declaration has sections of its own, so that the linker drops what a program cannot reach (§5, §6). Debug information never takes ROM (§8). |
| The JavaScript host keeps debug information outside the memory of the machine: a `{src, label, start, end}` object for each ROM quad, and the source text of each module ([core.js], [udbg.md]). | Debug information is in DWARF sections beside the ROM, and an image boots the same with or without them. They carry the source texts and the start and end of the source range of each instruction, so that the tables of the uFork debugger can be filled from them (§8). |
| Positions in IR debug objects count Unicode code points from the start of the source ([ir.md]). | Columns and source ranges count code points too, so that the debug information of converted IR modules carries over (§5.8, §8.3). |
| WASM memory is little-endian ([core.js]). The playground uploads a ROM to the FPGA as 16-bit big-endian words, starting at quad 0 ([tools_ui.js], [fomu.js]). | The byte order of a file is that of the target's words: little-endian for 32-bit targets, big-endian for the FPGA. The segment is the ROM as the machine holds it, which a loader copies without decoding (§3, §7). |
| An aborted transaction reports its reason to the host through the audit callback, but not the instruction that aborted ([core.js], [core.rs]). | The reason of an abort that the compiler generates names the kind of failure and its site (§8.7). |
| Selector tags are fixnums from tag blocks that the linker places (grammar §4.4, §6 rule 13), and a symbol is one quad per name for the whole program (grammar §7). | A tag block is an ELF symbol that the linker places, as it places common symbols, and each Furca symbol is a COMDAT group, of which the linker keeps one copy (§5.3, §5.4, §6). |
| A Furca module can import modules in uFork's assembly, Scheme and Humus by URL (grammar §4.1). | The build tool converts their IR into objects, so that the linker sees only objects (§5.8). |
| Mixins and the default members of protocols are compiled into every type that uses them (grammar §4.4, §4.5, §7). | An object carries an interface that keeps their bodies, so that importing modules can be compiled from the object (§5.7). |

[ir.md]: https://github.com/organix/uFork/blob/main/docs/ir.md
[vm.md]: https://github.com/organix/uFork/blob/main/docs/vm.md
[boot.md]: https://github.com/organix/uFork/blob/main/docs/boot.md
[udbg.md]: https://github.com/organix/uFork/blob/main/docs/udbg.md
[sponsor.md]: https://github.com/organix/uFork/blob/main/docs/sponsor.md
[cpu.md]: https://github.com/organix/uFork/blob/main/fpga/cpu.md
[monitor.md]: https://github.com/organix/uFork/blob/main/fpga/fomu/cpu/monitor.md
[loader.js]: https://github.com/organix/uFork/blob/main/vm/js/loader.js
[core.js]: https://github.com/organix/uFork/blob/main/vm/js/core.js
[ufork.js]: https://github.com/organix/uFork/blob/main/vm/js/ufork.js
[core.rs]: https://github.com/organix/uFork/blob/main/vm/rs/src/core.rs
[lib.rs]: https://github.com/organix/uFork/blob/main/vm/rs/src/lib.rs
[tools_ui.js]: https://github.com/organix/uFork/blob/main/apps/playground/tools_ui.js
[fomu.js]: https://github.com/organix/uFork/blob/main/apps/playground/fomu.js
[dev.asm]: https://github.com/organix/uFork/blob/main/lib/dev.asm
[scm.asm]: https://github.com/organix/uFork/blob/main/lib/scm.asm
[elf]: https://gabi.xinuos.com/
[dwarf]: https://dwarfstd.org/

Three approaches were considered:

| Approach | For | Against |
|---|---|---|
| uFork's IR, a JSON document ([ir.md]), as the object file, laid out by uFork's loader | No new format, and uFork's tools read it. | No place for tag blocks, symbols, interfaces, stack layouts or type names. JSON is large, and its names are resolved at every load, which a small device cannot do. The loader keeps every quad of every module. |
| ELF with a uFork machine type, and DWARF for debugging | A standard structure that generic tools read, such as `readelf`, `nm`, `objcopy`, `strip` and DWARF dumpers. Proven mechanisms for what the linker needs: relocations, sections per declaration with garbage collection, COMDAT groups and build ids. DWARF has line tables with columns, call frame information, location lists, descriptions of types, and ranges of codes for vendor extensions. | ELF relocations write words of a fixed width, so an object is made for one word format. DWARF describes registers and byte-addressed memory, not a linked stack of quads and actors, so uFork needs conventions and a few vendor codes. A uFork disassembler and debugger are still needed. |
| An own container whose quad fields stay symbolic until linking | One object for every target. Debug information made for actors, messages and the linked stack. | Every tool is new: a dumper, the linker and the debugger. |

The second approach was chosen (§11). This draft meets its drawbacks as follows:

- Objects are made per word format (§3.1). The compiler needs the target anyway, and the objects of a 32-bit target serve the JavaScript host, the Rust virtual machine and a C emulator alike.
- DWARF's registers and addresses get uFork meanings: byte addresses in ROM, registers for the stack, the message and the state, and addresses on the stack that count items (§8.2). The call frame information is standard DWARF; a few vendor codes cover the rest.
- A loader reads only the ELF header, the program headers and two notes, all of fixed layout, and copies one segment (§7.4).

## 2. Overview

```text
main.furca --compile--> main.o -----------------+
                                                +--link--> blinker.elf   the ROM of the program
dev.asm --assemble--> IR --convert--> dev.o ----+
```

The toolchain writes two kinds of ELF files:

| Kind | ELF type | Extension | Written by | Read by | Content |
|---|---|---|---|---|---|
| object | `ET_REL` | `.o` | the compiler, or the build tool from the IR of another uFork language | the compiler, for the modules that import it, and the linker | one module: sections of quads with their relocations, symbols, imports, an interface and, in debug builds, DWARF |
| image | `ET_EXEC` | `.elf` | the linker | the loaders of the virtual machines, the uploader of the FPGA, the debugger | the ROM of one program for one target as one segment, notes on the target and the devices that the program needs and, in debug builds, symbols and DWARF |

Objects are made for the word format of a target, and the linker combines only objects of one format: 32-bit little-endian objects for the JavaScript host, the Rust virtual machine and a C emulator, 16-bit big-endian objects for the FPGA, and 64-bit little-endian objects for the virtual machine of the operating system (`Vm.Os`, grammar §8.8). The `Vm` of the target decides the word format. An image holds the ROM exactly as the target holds it, from quad 0, so that a loader copies it into memory or flash, or an emulator runs it in place.

The build profile, `Profile.Debug` or `Profile.Release` of `std.build` (grammar §8.8), decides how much the compiler optimizes and whether the files carry debug information (§9). It does not change what a program means.

This draft does not cover:

- loading programs into a running machine, as an operating system inside the virtual machine would; [addendum A](object-format-dynamic.md) drafts ELF shared objects for such a loader;
- snapshots of RAM, which would also have to save the state of the devices (see `h_snapshot` in [core.js]);
- archives that bundle the objects of a package, for which `ar` archives would serve, compression and signatures.

## 3. ELF conventions

### 3.1 Header

The files are ELF files as the [ELF specification][elf] defines them: 32-bit ELF files for targets with 16-bit and 32-bit words, and 64-bit ELF files, with the `Elf64_` structures, for targets with 64-bit words. The fields of the ELF header that uFork fixes:

| Field | Objects | Images |
|---|---|---|
| `EI_CLASS` | `ELFCLASS32` for targets with 16-bit and 32-bit words, `ELFCLASS64` for targets with 64-bit words | the same |
| `EI_DATA` | `ELFDATA2LSB` for targets with 32-bit and 64-bit words, `ELFDATA2MSB` for targets with 16-bit words | the same |
| `EI_OSABI` | `ELFOSABI_NONE` | the same |
| `e_type` | `ET_REL` | `ET_EXEC` |
| `e_machine` | `EM_UFORK`, 0x5546: an unofficial number, which the maintainers of the ELF specification have not assigned; it stays unofficial (§11) | the same |
| `e_flags` | bit 0 `EF_UFORK_WORD16`: the words have 16 bits; the other bits are 0 | the same |
| `e_entry` | 0 | the address of the entry quad: 16 × *Q* (§3.2) |

The class and the flags together give the width of a word: 16 bits with `EF_UFORK_WORD16`, otherwise 32 bits in `ELFCLASS32` and 64 bits in `ELFCLASS64`, where `EF_UFORK_WORD16` is not allowed. A reader rejects a file whose class, machine or flags it does not know. The linker rejects objects whose class, byte order or flags differ from those of the target.

### 3.2 Addresses

ELF addresses, offsets and sizes count bytes. Let *W* be the size of a word in bytes, 2, 4 or 8, and *Q* = 4 × *W* the size of a quad, 8, 16 or 32.

- A quad is four words, in the order T, X, Y, Z, each in the byte order of `EI_DATA`.
- The quad at ROM offset *q* has the address *q* × *Q*, and its field *f*, from 0 for T to 3 for Z, is at *q* × *Q* + *f* × *W*.
- A ROM pointer is an address divided by *Q*.
- Sections of quads are aligned to *Q*, and their sizes are multiples of *Q*.

DWARF uses the same addresses (§8.2).

### 3.3 Processor-specific values

ELF reserves ranges of numbers for each processor. uFork uses them as follows:

| Kind | Name | Value | Meaning |
|---|---|---|---|
| section type | `SHT_UFORK_IMPORTS` | 0x70000001 | the imports of an object (§5.6) |
| section type | `SHT_UFORK_INTERFACE` | 0x70000002 | the interface of an object (§5.7) |
| symbol type | `STT_UFORK_TAGS` | 13, `STT_LOPROC` | a tag block (§5.3) |
| section index | `SHN_UFORK_TAGS` | 0xff00, `SHN_LOPROC` | a tag block that the linker places (§5.3) |
| relocation types | `R_UFORK_NONE` to `R_UFORK_ABS64` | 0 to 8 | §4.2 |

The notes of the owner `Furca` have the types `NT_FURCA_MODULE` 1 (§5.5), `NT_FURCA_TARGET` 2 and `NT_FURCA_DEVICES` 3 (§7.3).

### 3.4 Notation

The contents of the Furca sections and notes use these types:

| Notation | Encoding |
|---|---|
| `u8`, `u16`, `u32` | an unsigned integer of 1, 2 or 4 bytes, in the byte order of the file |
| `i32` | a signed integer of 4 bytes, two's complement, in the byte order of the file |
| `uleb`, `sleb` | an unsigned or signed integer in LEB128, as in DWARF |
| `str` | a `uleb` length in bytes, followed by that many bytes of UTF-8 |
| `hash` | 32 bytes: a SHA-256 digest |
| `vec(T)` | a `uleb` count, followed by that many `T` |

Positions in source text count Unicode code points from the start of the text, beginning at 0, as IR debug objects do ([ir.md]). Lines and columns count from 1; columns count code points.

## 4. Words and relocations

### 4.1 Words

A word encodes a value as the target does ([vm.md], [cpu.md]):

| Value | 64 bits | 32 bits | 16 bits |
|---|---|---|---|
| fixnum *n* | `0x8000000000000000 \| (n & 0x7FFFFFFFFFFFFFFF)`, for *n* from −2^62 to 2^62 − 1 | `0x80000000 \| (n & 0x7FFFFFFF)`, for *n* from −2^30 to 2^30 − 1 | `0x8000 \| (n & 0x7FFF)`, for *n* from −2^14 to 2^14 − 1 |
| ROM pointer to quad *q* | *q*, for *q* below 2^60 | *q*, for *q* below 2^28 | *q*, for *q* below 2^14 |

The limits of ROM pointers follow from the four bits that the Rust virtual machine masks as the type tag (`MSK_RAW` in [lib.rs]); 64-bit words keep the same four bits at their top.

The compiler writes two kinds of words directly, because they are the same in every image: fixnums, which include op-codes and qualifiers, and the pointers to the reserved quads 0 to 15, in the order of [vm.md]: `#?`, `#nil`, `#f`, `#t`, `EMPTY_DQ`, `#type_t`, `#fixnum_t`, `#sponsor_t`, `#actor_t`, `PROXY_T`, `STUB_T`, `#instr_t`, `#pair_t`, `#dict_t`, `FWD_REF_T` and `FREE_T`. The instruction `end commit`, the quad `[#instr_t, +15, +1, #?]` ([vm.md]), is the words 0x0000000B, 0x8000000F, 0x80000001 and 0x00000000, which a little-endian file holds as the bytes `0B 00 00 00  0F 00 00 80  01 00 00 80  00 00 00 00`. With 64-bit words, the same quad is 0x000000000000000B, 0x800000000000000F, 0x8000000000000001 and 0.

The qualifiers of the qualified op-codes are these fixnums, as uFork's `ufork.js` defines them:

| Op-code | Qualifiers |
|---|---|
| `sponsor` | `new` 0, `memory` 1, `events` 2, `cycles` 3, `reclaim` 4, `start` 5, `stop` 6 |
| `actor` | `send` 0, `post` 1, `create` 2, `become` 3, `self` 4 |
| `dict` | `has` 0, `get` 1, `add` 2, `set` 3, `del` 4 |
| `deque` | `new` 0, `empty` 1, `push` 2, `pop` 3, `put` 4, `pull` 5, `len` 6 |
| `alu` | `not` 0, `and` 1, `or` 2, `xor` 3, `add` 4, `sub` 5, `mul` 6, `div` 7, `lsl` 8, `lsr` 9, `asr` 10, `rol` 11, `ror` 12 |
| `cmp` | `eq` 0, `ge` 1, `gt` 2, `lt` 3, `le` 4, `ne` 5 |
| `end` | `abort` −1, `stop` 0, `commit` +1 |

Relocations fill in all other words (§4.2). In an object, a word that a relocation fills in holds 0, because the addend is in the relocation.

There are no RAM pointers and capabilities in objects and images, because nothing in ROM refers to RAM: a program gets its device capabilities from the message of the bootstrap actor (grammar §4.6). A machine has them in RAM, though, and a debugger that reads RAM must tell them apart. They keep the type bits of `MUT_RAW` and `OPQ_RAW` in [lib.rs], with the offset *r* of a quad in RAM:

| Value | 64 bits | 32 bits | 16 bits |
|---|---|---|---|
| RAM pointer to quad *r* | `0x4000000000000000 \| r`, for *r* below 2^60 | `0x40000000 \| r`, for *r* below 2^28 | `0x4000 \| r`, for *r* below 2^12 ([cpu.md]) |
| capability of quad *r* | `0x6000000000000000 \| r`, for *r* below 2^60 | `0x60000000 \| r`, for *r* below 2^28 | `0x6000 \| r`, for *r* below 2^12 ([cpu.md]) |

The other patterns of the top four bits, `0001`, `0010`, `0011`, `0101` and `0111`, are not used.

### 4.2 Relocations

Objects use relocations of the type `Elf32_Rela`, or `Elf64_Rela` in 64-bit ELF files: `r_offset` is the offset of the word in its section, and `r_addend` holds the addend *A*. *S* is the value of the symbol: an address once the linker has laid out the program, or the value of an absolute symbol.

| Type | Value | Word | Computation | Checks |
|---|---|---|---|---|
| `R_UFORK_NONE` | 0 | none | none | none |
| `R_UFORK_VALUE32` | 1 | 32 bits | for a symbol defined in a section, the ROM pointer (*S* + *A*) / *Q*; for an absolute symbol, *S*, which is a word of the target, with *A* = 0 | *S* + *A* is a multiple of *Q* and lies inside the image |
| `R_UFORK_TAG32` | 2 | 32 bits | the fixnum *S* + *A*, where *S* is the base of a tag block and *A* the position of a member in it | the fixnum fits the target (§4.1) |
| `R_UFORK_VALUE16` | 3 | 16 bits | as `R_UFORK_VALUE32` | as `R_UFORK_VALUE32` |
| `R_UFORK_TAG16` | 4 | 16 bits | as `R_UFORK_TAG32` | as `R_UFORK_TAG32` |
| `R_UFORK_ABS32` | 5 | 32 bits | *S* + *A*, as a plain number | none |
| `R_UFORK_VALUE64` | 6 | 64 bits | as `R_UFORK_VALUE32` | as `R_UFORK_VALUE32` |
| `R_UFORK_TAG64` | 7 | 64 bits | as `R_UFORK_TAG32` | as `R_UFORK_TAG32` |
| `R_UFORK_ABS64` | 8 | 64 bits | *S* + *A*, as a plain number | none |

One relocation type covers both kinds of symbol, so that the compiler can refer to an import without knowing whether its value is a quad or a fixnum, which it often does not know for an import from another language. `R_UFORK_ABS32` and `R_UFORK_ABS64` serve the DWARF sections, which hold addresses, offsets and tags as plain numbers (§8): offsets always have 4 bytes, and addresses and tags have 8 bytes in 64-bit ELF files.

### 4.3 References

| A word that refers to | Relocation against | Addend |
|---|---|---|
| a quad of the same module | the section symbol of the quad's section | the offset of the quad in the section |
| an export of another module | the undefined symbol of that export (§5.2) | 0 |
| a Furca symbol, such as `#hello` | the symbol of its COMDAT group (§5.4) | 0 |
| the tag of a member of a protocol | the symbol of the protocol's tag block (§5.3) | the position of the member |

## 5. Object files

### 5.1 Sections

The flags are written as `readelf` writes them: `A` allocated, `X` executable, `G` member of a group, `I` with a section index in `sh_info`.

| Section | Type | Flags | Content |
|---|---|---|---|
| `.text.`*name* | `SHT_PROGBITS` | `AX` | the instructions of the top-level declaration *name*: a function, the methods of a record or an enum, an actor with its handlers, `boot` or `test`, each with the lambdas and continuations inside it |
| `.rodata.`*name* | `SHT_PROGBITS` | `A` | the other quads of the declaration: constants and literal data, custom types, the reasons of generated aborts |
| `.rodata.#`*atom*, `.rodata.#:symbol_t` | `SHT_PROGBITS` | `AG` | the quads of an atom, and the type of atoms (§5.4) |
| `.group` | `SHT_GROUP` | | a COMDAT group for each atom and one for `symbol_t` (§5.4) |
| `.rela`*section* | `SHT_RELA` | `I`, and `G` in a group | the relocations of *section* (§4.2) |
| `.symtab`, `.strtab`, `.shstrtab` | | | the symbols (§5.2) and the names |
| `.note.furca` | `SHT_NOTE` | | the module note (§5.5) |
| `.furca.imports` | `SHT_UFORK_IMPORTS` | | the imported modules (§5.6) |
| `.furca.interface` | `SHT_UFORK_INTERFACE` | | the interface (§5.7) |
| `.debug_*`, `.rela.debug_*` | `SHT_PROGBITS`, `SHT_RELA` | | in debug builds only: DWARF (§8) |

Each top-level declaration has sections of its own, as `-ffunction-sections` and `-fdata-sections` give C, so that the linker can drop each declaration that a program does not use (§6). A declaration without data has no `.rodata` section. The split between `.text` and `.rodata` tells disassemblers which quads are instructions; the image joins both into its ROM (§7.1). The compiler writes the quads of a body in the order in which they run where it can, so that the next instruction is mostly the following quad. The fields that the arity of a custom type leaves unused hold `#?`.

### 5.2 Symbols

The name of a symbol is the name of its module, `::` and the name of the declaration, such as `examples.hello::boot`. The name of a module is its package path, such as `examples.hello` (grammar §4.1), or, for a module that is imported by a src string, its absolute src, such as `https://ufork.org/lib/dev.asm`. The compiler resolves a relative src as uFork's loader does, relative to the src of the importing module ([loader.js]). The names of declarations contain no `:`, so the module is the part before the last `::`.

| Symbol | Binding | Type | Section | Value |
|---|---|---|---|---|
| export that is code: a function, method, actor, `boot` or `test` | `GLOBAL` | `FUNC` | its `.text` section | its offset; `st_size` is its size in bytes |
| export that is data in ROM: a constant such as a list, the custom type of a record or an enum case | `GLOBAL` | `OBJECT` | its `.rodata` section | its offset and size |
| export whose value is a fixnum or a reserved quad | `GLOBAL` | `OBJECT` | `SHN_ABS` | the word of the target |
| imported name | `GLOBAL` | `NOTYPE` | `SHN_UNDEF` | 0 |
| private declaration, in debug builds only | `LOCAL` | `FUNC` or `OBJECT` | its section | its offset and size |
| tag block | §5.3 | `STT_UFORK_TAGS` | §5.3 | §5.3 |
| atom | `WEAK` | `OBJECT` | its group's section (§5.4) | 0 |
| section | `LOCAL` | `SECTION` | the section | 0 |

Hidden exports are private declarations that the bodies and constants in the interface use (§5.7): code compiled from those bodies in other modules refers to them. They have the visibility `STV_HIDDEN`; the linker resolves them like other global symbols, and the visibility records that no source may import them. A release object has only the symbols that linking needs: no local symbols for private declarations.

The names of the declarations that a module exports:

| Declaration | Name | Value |
|---|---|---|
| `const c` | `c` | the value of the constant |
| `fn f` | `f` | the first instruction of the function |
| method `m` of a record or an enum `T` | `T.m` | the first instruction of the method |
| `actor A` | `A` | the first instruction of its behavior |
| `actor A` with fields | also `A#new` | the first instruction of its constructor: a procedure that takes the state parameters like the arguments of a function and returns the behavior value `code,state`. It computes the initial values of the fields, which may use private declarations; other modules call it for `A(…)` |
| `record R` | `R` | its custom type |
| `case C` of `enum E` | `E.C.type`, and `E.C` for a case without fields | the custom type of the case; `E.C` is the value of a case without fields, a quad of that type |
| `protocol P` | `P#tags` | its tag block (§5.3) |
| `boot` | `boot` | the behavior of the bootstrap actor (grammar §4.6) |
| `test` | `test` | the behavior that runs the tests of the module (grammar §4.6) |

Mixins and type aliases have no symbol; importing modules find them in the interface. A constant whose value is an import of its module is an alias (§5.6), because an ELF symbol cannot be defined as another one.

### 5.3 Tag blocks

Each tag block that a module owns is a symbol of the type `STT_UFORK_TAGS` whose `st_size` is the number of its tags: one for each handler signature and event, in declaration order (grammar §4.4).

- The symbol of protocol `P` is `module::P#tags`, and that of the block of the selector handlers of `actor A` is `module::A#tags`. A block of private tags, such as the labels with which an actor subscribes to events and the tags with which its callback actors report `refused` and `ended` (grammar §7), is a local symbol with a name that the compiler makes up, such as `blinker.main::Blinker#labels`.
- A block that the linker places has the section index `SHN_UFORK_TAGS` and the value 0, as a common symbol has `SHN_COMMON`. A block that `at` fixes is absolute: `SHN_ABS`, with its base as the value, which may be negative.
- A module that uses the tags of another module's protocol refers to its block through an undefined symbol, and to a tag through a relocation `R_UFORK_TAG16`, `R_UFORK_TAG32` or `R_UFORK_TAG64` with the position of the member as the addend (§4.3).
- A projection owns no block: its members keep the tags of the protocol that it projects (grammar §4.4).

### 5.4 Atoms

A symbol of Furca, such as `#hello`, is one quad per name for the whole program (grammar §7). It is called an atom here, as grammar §3.5 calls it, to tell it from the symbols of ELF. Each object that uses an atom carries a copy of it in a COMDAT group, a section `SHT_GROUP` with the flag `GRP_COMDAT`, whose signature is the name of the atom with its `#`:

- `.rodata.#hello` holds the quad `[symbol_t, name, #?, #?]` followed by the pairs `[#pair_t, code point, next, #?]` of the name, the last of them with `#nil` as next;
- `.rela.rodata.#hello`, in the same group, holds its relocations;
- the symbol `#hello`, `WEAK` and `OBJECT`, is at offset 0 of `.rodata.#hello`, and its size is that of the section.

The custom type `symbol_t` of the atoms, `[#type_t, +1, #?, #?]` like the `symbol_t` of uFork's Scheme ([scm.asm]), is in a group of its own with the signature `#:symbol_t`, in the section `.rodata.#:symbol_t`. Atom names are identifiers (grammar §3.5), so no atom begins with `#:`, which is reserved for the toolchain. The linker keeps one copy of each group (§6).

Sections outside a group refer to an atom through its symbol, never through the section symbol of the group's section: the ELF specification forbids references from outside a group to its local symbols, because the linker discards all copies of the group but one.

### 5.5 Module note

`.note.furca` holds one note `NT_FURCA_MODULE` of the owner `Furca`:

| Field | Type | Meaning |
|---|---|---|
| profile | `u8` | 0 debug, 1 release (§9) |
| name | `str` | the name of the module, as in symbol names (§5.2) |
| language | `str` | `furca`, or the uFork language from which the module was converted: `asm`, `scm` or `hum` |
| producer | `str` | the name and version of the compiler or converter, such as `furca 0.1.0` |
| source | `hash` | the SHA-256 digest of the source text in UTF-8 |

### 5.6 Imports

`.furca.imports` names the modules that the linker must collect, and what the symbol table cannot say about imports:

| Field | Type | Meaning |
|---|---|---|
| modules | `vec(module)` | the imported modules |
| types | `vec(typed name)` | the imported names to which an import item gives a type |
| aliases | `vec(alias)` | the exports whose value is an import |

| Entry | Field | Type | Meaning |
|---|---|---|---|
| module | name | `str` | the name of the module, as in symbol names (§5.2) |
| module | form | `u8` | 0 package path, 1 src string |
| module | interface | `hash` | for a Furca module, the hash of the interface (§5.7) against which the compiler checked this module; otherwise all zeros |
| typed name | symbol | `str` | the undefined symbol |
| typed name | type | `str` | the type that the import item gives, in Furca syntax, such as `Fixnum` (grammar §4.1) |
| alias | symbol | `str` | the exported name, such as `examples.config::port` |
| alias | target | `str` | the symbol whose value it has |

The build tool finds the object of a package path in its package, and makes the object of a src string by converting the IR of the module (§5.8). The types tell the linker how to check constants from other languages (grammar §6 rule 19); the compiler has already checked the types of names from Furca modules against their interfaces.

### 5.7 Interface

The interface lets the compiler compile the modules that import this one without its source, and lets the linker detect an importer that was compiled against an older interface. `.furca.interface` holds:

| Field | Type | Meaning |
|---|---|---|
| hash | `hash` | the SHA-256 digest of the rest of the section |
| text | `str` | the declarations, in Furca syntax |
| hidden | `vec(str)` | the names in `text` that importing modules may not use |
| origins | `vec(origin)` | where the bodies in `text` come from |

The text is a module in the syntax of grammar §4, with one relaxation: functions, handlers and actors may omit their bodies, as protocol members do, and fields their types and initial values. The compiler prints it canonically, so that its hash changes only when the declarations do: the tokens of each declaration, separated by one space, or by one line break where the source breaks the line, without comments; the bodies that importing modules do not compile are left out, and of the fields of actors all but `let` or `var` and the name, such as `var count`. It contains:

- the imports that the declarations below need;
- the exported declarations with their complete signatures: type parameters and bounds, parameters with types and default values, and return types, also those that the compiler inferred; records and enums with their fields and method signatures; protocols with their members in tag order and their `at`; actors with their state parameters, conformances, mixins, and handler and event signatures, and the names of their fields, which tell importing modules that the actor has a constructor (§5.2); constants with their values;
- verbatim, the bodies that importing modules compile into their own code: those of mixins and of the default members of protocols (grammar §4.4, §4.5, §7);
- the private declarations that those bodies, the constants and the signatures use, such as a private record that an exported function returns, and those that these use in turn, without their bodies, listed in `hidden` and exported, with their members, as hidden symbols (§5.2).

An inferred return type is written with the names that the module has for it. When it has none, because the type belongs to a module that this one does not import, the function has no return type in the text, and the compiler reports its use in another module.

An origin maps a body back to the source: the `uleb` start of the body in `text`, its `uleb` length and the `uleb` start of the same text in the source. Code that another module compiles from the body thereby gets the positions of the original source in its debug information (§8.3).

A module without exported declarations, such as a program with only `boot`, has an empty text: `boot` and `test` belong to the tools, not to importing modules.

### 5.8 Modules in other uFork languages

The build tool compiles a module in assembly, Scheme or Humus to IR with uFork's tools and converts the IR to an object for the word format of the target:

- every pair, dict, quad, instruction and custom type of the IR becomes a quad, in the order in which uFork's loader allocates them ([loader.js]), and each definition of the IR, with the nodes inside it, becomes a section: `.text.`*name* when it is an instruction, `.rodata.`*name* otherwise;
- op names and qualifiers become fixnums, literals and built-in types the pointers to the reserved quads, references to definitions relocations, and references to imports relocations against undefined symbols, such as `https://ufork.org/lib/std.asm::cust_send`;
- the exports of the IR become global symbols, absolute for fixnums and literals; an export that refers to an import becomes an alias;
- the object has no tag blocks and no atoms, and the text of its interface is empty, so that its names are `Any` to Furca unless an import item gives them a type (grammar §4.1);
- a module whose URL is `https://ufork.org/lib/list.asm` is the object `https/ufork.org/lib/list.asm.o` in a search directory: the URL with `://` replaced by `/` and `.o` added. Relative imports are resolved against the URL of the module, so that every symbol has the full URL of its module. The parts of such a URL after `://` are not empty, not `.` or `..`, and made of letters, digits, `.`, `_` and `-`, so that the path stays in the search directory;
- in a debug build, the `debug` objects of the IR become rows of the line table, with the length of their range as extent (§8.3), their labels become local symbols, the source text goes into the line table's file entry, and the compilation unit has the language code of the source language (§8.2).

**Implementation.** For assembly, `compile/furca-assemble` of the Furca repository writes these objects from the source, without uFork's tools. It is written in Furca and makes the same quads as uFork's assembler, which `std/run-tests.sh` checks for uFork's library. It does not write debug information yet, also not in a debug build. No tool converts modules in Scheme or Humus yet.

## 6. Linking

The linker makes an image from the objects of a program. It is Furca's own linker: the relocations, tag blocks and checks are particular to uFork, and generic ELF linkers do not know them. Its inputs are the objects, the build environment (`BuildEnv` of grammar §8.8: target, profile and features) and the root: the symbol `boot` of the module that the manifest names in `Product.Program`, such as `examples.hello::boot`. A test image is a program too: its root is the `boot` of a harness that runs the `test` exports of the modules under test.

The linker works in these steps:

1. **Collect.** Starting from the object of the root's module, it collects the objects of the modules that `.furca.imports` names, and so on. All of them must have the byte order and flags of the target (§3.1). The imports form no cycle; uFork's loader deadlocks on one ([loader.js]).
2. **Check interfaces.** For each import of a Furca module, the interface hash that the importer recorded must be the hash in the imported object's `.furca.interface`; otherwise the importer is out of date.
3. **Resolve symbols.** Every undefined symbol must have a global definition, hidden ones included, and every alias takes the value of its target. Two global definitions of one name are an error. Of the COMDAT groups with the same signature, the linker keeps the copy of the first object in the order of step 6 and discards the others; the references to the atom then resolve to the kept copy.
4. **Place tags.** Fixed blocks keep their bases, and fixed blocks that overlap are an error (grammar §6 rule 13). The other blocks, in the order of their symbols' names, each get the lowest base from 0 upward at which they overlap no block placed before. The linker places the blocks of all collected objects before it drops anything, and a compiler emits the same blocks in both profiles, so the debug and release images of a program use the same tags: a message recorded on a device that runs a release build can be decoded with the debug information of the debug build.
5. **Collect garbage.** It keeps the section that defines the root and, repeatedly, every section to which a relocation of a kept section refers. Absolute symbols and tag blocks keep nothing. It drops the rest: the exports that the program does not use, the tests of a program image, and whole modules such as [dev.asm] when the program uses only constants from them. uFork's loader keeps every quad of every module; the linker drops what is unreachable in both profiles.
6. **Lay out.** The section `.rom` of the image starts with the reserved quads 0 to 15 ([vm.md]), which the linker writes. Quad 16 is the entry `[#instr_t, dup, +0, root]`, a `dup 0` that changes nothing and continues at the root, as the entry quad of the playground does ([tools_ui.js]). Then come the kept sections of the modules, in depth-first post-order of the imports from the root module, that is imported modules before the modules that import them, in the order of the modules in `.furca.imports`; the sections of an object follow in the order of its section headers.
7. **Relocate.** It applies the relocations of the kept sections and of the DWARF sections, and checks the ranges (§4.2). In the DWARF, the address of a dropped section becomes a tombstone, all bits set in the width of the field, as LLD writes it, so that debuggers ignore it; and the offsets from one DWARF section into another are rebased (§8.1).
8. **Check.** As uFork's loader does, the linker checks that the T field of every quad of a custom type is a type, that each quad has the fields of its type's arity, and that the data that instructions walk contain no cycles ([loader.js]). For an imported name with a type (§5.6), a constant must have that type (grammar §4.1, §6 rule 19): a fixnum for `Fixnum`, a list of fixnums for `[Fixnum]`, and so on; instructions and behaviors are taken on trust.
9. **Write.** It writes the image (§7), in a debug build with the symbols and the DWARF of the kept sections, at their addresses in `.rom`.

The linker never merges equal quads, although ROM is immutable: neither sections with the flag `SHF_MERGE` nor identical code. `==` compares pairs, dicts and most records by identity (grammar §4.8), so a merge would make constants equal that the program sees as different, and would do so only in the builds that merge.

The linker reports these errors: an object for another target, a cycle of imports, an object that is out of date, an undefined or doubly defined symbol, fixed tag blocks that overlap, a value out of range, a constant of the wrong type, an image too large for the ROM of the target, and a missing `boot`.

**Implementations.** The linker is written in Furca, in `link/` of the Furca repository (the modules `furca.link.*`), and runs as a uFork program in `furca-emu`. It links images for all three word formats and the shared objects of [addendum A](object-format-dynamic.md); `link/README.md` describes how to build and run it. It is built by an earlier image of itself, kept in `seed/`, and links itself into the same image, byte for byte. A module imported by a src string, such as [dev.asm], is linked when its object (§5.8) is in a search directory. When there is none, that is an error only if step 5 keeps a section that refers to the module: the demos in uFork's library import modules that a program may not need. The programs of the toolchain take the device keys from `ufork.dev` in `link/ufork/dev.furca`, a module of absolute symbols that step 5 drops from every image, so that the bootstrap needs no assembly.

## 7. Images

### 7.1 Layout

An image consists of:

| Part | Content |
|---|---|
| ELF header | §3.1 |
| program headers | a `PT_LOAD` for the ROM and a `PT_NOTE` for the notes |
| segment | the ROM (§7.2), at a file offset that is a multiple of *Q* |
| notes | the sections `.note.gnu.build-id` and `.note.furca` (§7.3) |
| debug builds only | the sections `.symtab` and `.strtab` with the symbols of the program, and the DWARF sections (§8) |
| section names and section headers | `.shstrtab` and the table of section headers |

The `PT_LOAD` header has `p_vaddr` and `p_paddr` 0, `p_filesz` and `p_memsz` equal to the size of the ROM, the flags `PF_R` and `PF_X`, and the alignment *Q*. The section `.rom`, of the type `SHT_PROGBITS` with the flags `AX` and the address 0, covers the segment exactly, so that tools that work on sections see the ROM and `objcopy -O binary` extracts it. The notes are not loaded; the `PT_NOTE` header lets a loader find them without reading section headers.

In a debug image, the symbols keep their names, and their values become addresses in `.rom`; tag blocks become absolute symbols whose values are their bases. A release image has no symbol table.

### 7.2 ROM

The segment holds the words of ROM from quad 0 to the top, encoded as §3.2 and §4.1 describe. This is what the ROM of the machine holds. A loader copies it into ROM, an emulator can run it in place, for example from flash, and the uploader of the FPGA sends it unchanged to the monitor ([monitor.md]). The reserved quads 0 to 15 are included, so that a loader can check them against those of its machine.

### 7.3 Notes

`.note.gnu.build-id` holds a note `NT_GNU_BUILD_ID` of the owner `GNU`. Its descriptor is a SHA-256 digest of what runs: `EI_DATA`, `e_machine` and `e_flags` as the header stores them, the descriptors of the notes in `.note.furca`, and the segment. It identifies the ROM and its target, for example in the cache of the build tool and in reports, and does not change when `strip` removes the symbols and the DWARF.

`.note.furca` holds two notes of the owner `Furca`. The descriptor of `NT_FURCA_TARGET`:

| Offset | Type | Field | Meaning |
|---|---|---|---|
| 0 | `u8` | machine | 0 `Js`, 1 `Rust`, 2 `Fpga`, 3 `Os` ([addendum A](object-format-dynamic.md)): the `Vm` of the build environment (grammar §8.8), for information |
| 1 | `u8` | profile | 0 debug, 1 release (§9) |
| 2 | `u16` | reserved | 0 |
| 4 | `u32` | ROM capacity | the size of the target's ROM in quads, against which the linker checked the image; 0xFFFFFFFF for a ROM of that size or larger, which only 64-bit words can address |

The descriptor of `NT_FURCA_DEVICES` is a sequence of `i32`, as many as it has room for: the keys of the devices that the program needs, as [dev.asm] defines them, taken from `Package.devices` for the profile of the build (grammar §8.8). A loader that does not offer one of these devices refuses to boot the image, instead of letting the program fail on a missing capability.

### 7.4 Booting

To boot an image, a loader reads the ELF header, the program headers and the notes, all of fixed layout, and nothing else:

1. It checks the class, the byte order, the machine, the flags and the type against its machine, checks that the segment fits its ROM, and checks the devices.
2. It copies the segment into ROM, from quad 0.
3. It starts the machine as [boot.md] describes: the processor creates the bootstrap actor with the code at `^0010` and sends it the dictionary of device capabilities.

The image needs nothing else from the loader; in particular, nothing in it initializes RAM.

## 8. Debug information

### 8.1 Where it is

Debug information is DWARF version 5 in the 32-bit DWARF format, with one compilation unit per module. Addresses have 4 bytes in 32-bit ELF files and 8 bytes in 64-bit ELF files.

- In a debug build, an object holds the DWARF of its module in sections `.debug_*`, with relocations for its addresses, offsets and tags (§4.2).
- The linker relocates them and writes them into the image, together with the symbols (§6). DWARF sections are not loaded, so a program runs the same with and without them.
- A release build has no debug information: neither its objects nor its image have DWARF sections. Its generated aborts still name the kind of failure (§8.7); to find the source of a failure, the program is built and run for debugging.

**In an object, the DWARF only adds.** Its sections come after all other sections and their names after all other names in `.shstrtab`, and it needs no symbols of its own, so that an object with DWARF and one without differ in nothing else:

- The sections are `.debug_info`, `.debug_abbrev`, `.debug_line`, `.debug_rnglists`, `.debug_loclists` and `.debug_frame`, each followed by its `.rela.debug_*` if it has relocations.
- Strings are inline, in `DW_FORM_string`; there is no `.debug_str` and no `.debug_line_str`.
- Addresses and tags are relocated against the symbols that the object has anyway, with the offset in the section or the position in the block as the addend.
- Location and range lists are named by their index, in `DW_FORM_loclistx` and `DW_FORM_rnglistx`. A list starts with the address of its section of code as the base address, and its entries are pairs of offsets, so that a list needs one relocation for each section.
- An offset from one DWARF section into another has no relocation: each object writes it as if its part began the section. There are only three kinds of them: the `debug_abbrev_offset` of a unit header; `DW_AT_stmt_list`, `DW_AT_loclists_base` and `DW_AT_rnglists_base`, which are the first attributes of the unit's DIE, in this order and in `DW_FORM_sec_offset`; and the CIE pointers in `.debug_frame`.

The linker joins the sections of the same name in the order of the objects (§6 step 6), and adds to each of these offsets the place where the part of the object begins. Objects without DWARF add nothing to them.

`strip` turns a debug image into one without symbols and DWARF and with the same build id, but its code stays that of a debug build (§9). Generic DWARF dumpers read images, which have no relocations; in objects, they cannot apply the relocations of uFork. `llvm-dwarfdump --verify` accepts the images but for one complaint: it does not know the operation `DW_OP_UFORK_nth` (§8.2), and reports every location that uses it as an invalid expression.

The DWARF holds what the uFork debugger already uses, the `debugs` and `module_texts` of its `rom` status ([udbg.md]), and adds what a Furca debugger needs to show variables, actors and messages, and to explain aborts.

### 8.2 The uFork machine in DWARF

DWARF describes machines with registers and byte-addressed memory. On uFork, its terms mean the following.

**Code addresses** are the byte addresses of §3.2: the instruction at ROM offset *q* has the address *q* × *Q*.

**Registers.** uFork has no registers in the usual sense. DWARF register numbers name the parts of the running continuation and its event:

| Number | Name | Meaning |
|---|---|---|
| 0 | `ip` | the instruction; the column of return addresses in call frame information |
| 1 | `sp` | the stack of the continuation |
| 2 | `msg` | the message of the event |
| 3 | `self` | the actor that handles the event |
| 4 | `state` | the state of that actor |

**Stack addresses.** An address on the stack is a position: `sp` + *n* is the item *n* places below the top, so deeper items have higher addresses, as on a machine whose stack grows downward. `DW_OP_deref` at such an address reads the item.

**Values** that DWARF reads from a register or the stack are words of the target (§4.1), which a debugger decodes as the machine does.

**Vendor codes** cover the rest. They come from the ranges that DWARF reserves for vendors and mean something only in files of the uFork machine. On 2026-12-18 their numbers were checked against the vendor codes that LLVM 23, GCC, binutils, libdwarf and elfutils know, and none of these gives them another meaning (§11). The operation and the line opcode have the highest codes of their ranges, since vendors count up from the lowest and only three operation codes were left:

| Kind | Name | Value | Meaning |
|---|---|---|---|
| language | `DW_LANG_UFORK_furca` | 0x8f01 | Furca |
| language | `DW_LANG_UFORK_asm`, `DW_LANG_UFORK_scheme`, `DW_LANG_UFORK_humus` | 0x8f02 to 0x8f04 | the languages of converted modules (§5.8) |
| calling convention | `DW_CC_UFORK_message` | 0xe0 | a body that a message starts: a handler, `boot` or `test` |
| calling convention | `DW_CC_UFORK_continuation` | 0xe1 | a body that the reply to an `await` starts |
| tag | `DW_TAG_UFORK_event` | 0x4f01 | an event of a protocol (§8.4) |
| tag | `DW_TAG_UFORK_fault` | 0x4f02 | the site of a generated abort (§8.7) |
| attribute | `DW_AT_UFORK_type` | 0x3d01 | a type or signature in Furca syntax, as a string, such as `List<Fixnum>` |
| attribute | `DW_AT_UFORK_behavior` | 0x3d02 | the address of the first instruction of a behavior |
| attribute | `DW_AT_UFORK_type_quad` | 0x3d03 | the address of the quad of a custom type |
| attribute | `DW_AT_UFORK_tag` | 0x3d04 | the tag of a member of a protocol, as `data4`, or `data8` in 64-bit ELF files |
| attribute | `DW_AT_UFORK_fault_kind` | 0x3d05 | the kind of a generated abort, as `data1` (§8.7) |
| operation | `DW_OP_UFORK_nth` | 0xff | pops a value and pushes what `nth` gives with the `sleb` operand (§8.5) |
| line opcode | `DW_LNE_UFORK_set_extent` | 0xff | the length of the source range of the next row (§8.3) |

Furca types are strings rather than DWARF type entries: they are generic and structural, and a debugger shows them as the source writes them. DWARF type entries describe what a debugger finds in memory: custom types, actors and protocols (§8.4).

### 8.3 Line table

Each compilation unit has a line table with one sequence for each of its sections of code.

- **Header.** `minimum_instruction_length` is *Q*, so that address advances count quads; `maximum_operations_per_instruction` is 1; `default_is_stmt` is false.
- **Files.** Directory 0 is empty, and the path of a file is the name of its package followed by the path of the file in the package, such as `examples/hello.furca`, so that no absolute path enters the file. Each file entry has `DW_LNCT_path`, `DW_LNCT_MD5` and, unless it is left out, the source text in `DW_LNCT_LLVM_source`, the code 0x2001 that LLVM uses for it. The text is included by default, like the `module_texts` of the uFork debugger, so that the debugger needs nothing but the image.
- **Rows.** Every instruction is covered by a row, which holds up to the address of the next row. A row's line and column are those of the start of the instruction's source range. `DW_LNE_UFORK_set_extent`, an extended opcode with a `uleb` operand, gives the length of the range in code points, so that a debugger can highlight it as the uFork debugger highlights `start` to `end`. Like `DW_LNE_set_discriminator`, it applies to the next row only, and a reader that does not know it skips it, as DWARF provides for extended opcodes.
- **Statements.** `is_stmt` marks the first instruction of a statement, where a breakpoint stops and a step ends. `prologue_end` marks the first instruction of a body after the code that dispatches on the message or takes the arguments apart, where a breakpoint on the body stops.
- **Generated code.** Code without a source of its own, such as the dispatch of a behavior, has the position of the declaration that it serves and no `is_stmt`, so that stepping passes over it. Code that the compiler made from the body of a mixin or of a default member in another module has rows in the source file of that module, at the positions that the origins of its interface give (§5.7).

### 8.4 Declarations

| Furca | DWARF |
|---|---|
| module | `DW_TAG_compile_unit` with `DW_AT_name` (the path of the source), `DW_AT_producer`, `DW_AT_language`, `DW_AT_low_pc` 0 and `DW_AT_ranges`; there is no `DW_AT_comp_dir` |
| function, method, lambda | `DW_TAG_subprogram` with `DW_AT_name`, `DW_AT_linkage_name` (its ELF symbol, if it has one), `DW_AT_low_pc`, `DW_AT_high_pc`, `DW_AT_frame_base` (`DW_OP_call_frame_cfa`), the position of its declaration, and the calling convention `DW_CC_normal` |
| handler, `boot`, `test` | the same, with `DW_CC_UFORK_message` |
| continuation of an `await` | a `DW_TAG_subprogram` with `DW_CC_UFORK_continuation`, inside the subprogram whose `await` it continues |
| actor; anonymous behavior; behavior that the compiler makes, such as the `stop` capability of a subscription or the cancel actor of a requestor | `DW_TAG_class_type` with `DW_AT_UFORK_behavior`. Its children: a `DW_TAG_member` for each field of the state, with its name and `DW_AT_UFORK_type`, in the order of the state's pair-list (grammar §7), the hidden fields `DW_AT_artificial` and with names in parentheses, such as `(subscriptions)`; a `DW_TAG_inheritance` for each protocol to which the actor conforms; an artificial subprogram for the dispatch at the address of the behavior; and the subprograms of its handlers |
| closure that the compiler makes of a named function, which takes the closure off the stack and enters the function | an artificial `DW_TAG_subprogram` named `f (closure)` |
| record, enum case | `DW_TAG_structure_type` named `R` or `E.C`, with `DW_AT_UFORK_type_quad`, and a `DW_TAG_member` for each field in order, with its name and `DW_AT_UFORK_type`; from the third field on, the quad holds the fields in a pair-list in its Z field (grammar §7) |
| protocol; the tags of an actor's own handlers | `DW_TAG_interface_type`, with a child for each tag in tag order: a `DW_TAG_subprogram` with `DW_AT_declaration` for a handler signature, a `DW_TAG_UFORK_event` for an event, each with its name, `DW_AT_UFORK_tag`, and its signature in `DW_AT_UFORK_type`, such as `on write(value: Any) -> Cell` |
| private tags | an artificial `DW_TAG_interface_type` whose children name what each tag stands for |
| `const` | `DW_TAG_constant` with `DW_AT_const_value` (§8.5) |
| parameter, variable | `DW_TAG_formal_parameter` or `DW_TAG_variable` with `DW_AT_UFORK_type`, and `DW_AT_location` or `DW_AT_const_value` (§8.5) |
| site of a generated abort | `DW_TAG_UFORK_fault` (§8.7) |

Some details that the table leaves open:

- **Names.** Bodies without a name in the source have one in parentheses: `(lambda)`, `(await)` for a continuation, `(dispatch)` for the dispatch of a behavior. A method is named `T.m`, as its symbol is.
- **Ranges.** `DW_AT_high_pc` is the size in bytes, in `data4`. A subprogram whose instructions are not in one piece has `DW_AT_ranges` instead of `DW_AT_low_pc` and `DW_AT_high_pc`.
- **Interface types.** A `DW_TAG_interface_type` with tags has a `DW_AT_linkage_name`, the name of the symbol of its tag block, such as `examples.cell::Cell#tags`, in images as in shared objects ([addendum A](object-format-dynamic.md), §11.3). The interface type of the tags of an actor's own handlers is artificial and has the name of its block, `A#tags`.
- **Conformances.** The `DW_AT_type` of a `DW_TAG_inheritance`, a `ref4`, refers to the interface type of the protocol. For a protocol of another module, the unit holds an interface type with only a name and `DW_AT_declaration`.
- **Types** are written in the canonical syntax of the compiler's messages, in which `Dict<K, V>` is `[K: V]` and `List<T>` is `[T]`.

A behavior without state, such as `boot`, needs no class type: the subprogram at its address names it. The tags in `DW_AT_UFORK_tag` are the plain numbers *base* + *position*, which relocations `R_UFORK_ABS32`, or `R_UFORK_ABS64` in 64-bit ELF files, against the tag blocks fill in.

With these entries, a debugger maps memory to Furca: the code of an actor leads through `DW_AT_UFORK_behavior` to its class type and the names of its fields, the T field of a quad through `DW_AT_UFORK_type_quad` to its record or enum case, and the tag of a message through `DW_AT_UFORK_tag` to the name of its selector.

### 8.5 Variables

uFork has no registers and no frame pointer. An instruction works on a linked stack, whose top is the `sp` of the continuation, and each event starts with an empty stack ([vm.md], [core.rs]). The compiler knows how many items the stack holds before each instruction, because every instruction has a fixed effect on the stack. This depth defines the canonical frame address (CFA) of each instruction: `sp` plus the depth, the stack below the items of the frame (§8.6).

The slots of a frame count from its bottom, starting at 0. A frame started by a message or a reply starts empty; a frame started by a call starts with the return address and the arguments that its caller pushed (grammar §4.2). Slot *s* has the stack address CFA − 1 − *s*, and the frame base of every subprogram is its CFA, so a variable in slot *s* has the location `DW_OP_fbreg −(1 + s)`.

Other variables live in the message or the state. Their locations compute the value and end with `DW_OP_stack_value`:

| Variable | Location |
|---|---|
| local variable, argument of a function | `DW_OP_fbreg −(1 + s)`: the item in slot *s* |
| the message of a handler as a whole, such as `caps` of `boot` | `DW_OP_reg2` |
| parameter of a handler | `DW_OP_breg2 0`, `DW_OP_UFORK_nth` *n*, `DW_OP_stack_value`; `by` of `on increment(by: Fixnum)`, whose message is `tag,by` (grammar §4.5), has *n* = −1 |
| field of an actor | `DW_OP_breg4 0`, `DW_OP_UFORK_nth` *n*, `DW_OP_stack_value` |
| variable that a continuation or a closure captured | `DW_OP_fbreg`: the code first unpacks the captured variables onto the stack |
| value that the compiler folded | `DW_AT_const_value` instead of a location |

`DW_OP_UFORK_nth` *n* applies an index as the instruction `nth` does ([vm.md]): +*n* takes item *n* of a pair-list and −*n* its tail after *n* pairs. A variable that moves, or that lives in different places in different parts of a body, has a location list in `.debug_loclists`. A list covers exactly the instructions before which the variable is on the stack; where no entry covers an address, the variable does not exist yet or is gone. A field that a handler assigns to lives on the stack of that handler, as a variable of its subprogram.

`DW_AT_const_value` holds a word of the target, in the form `DW_FORM_data2`, `DW_FORM_data4` or `DW_FORM_data8`. When the value is a quad, a relocation `R_UFORK_VALUE16`, `R_UFORK_VALUE32` or `R_UFORK_VALUE64` fills it in, as in a quad.

### 8.6 Frames

`.debug_frame` describes the frames with the instructions of standard DWARF:

- Each CIE has the version 4, an empty augmentation, `address_size` 4, or 8 in 64-bit ELF files, `segment_selector_size` 0, `code_alignment_factor` *Q*, `data_alignment_factor` −1 and `return_address_register` 0.
- The CFA is `sp` plus the depth: `DW_CFA_def_cfa` 1, 0 at the start of a body, and `DW_CFA_def_cfa_offset` *d* wherever the depth changes, after a `DW_CFA_advance_loc` that counts quads. At an instruction whose depth is *d*, slot *s* is the item *d* − 1 − *s* places below the top.
- An instruction where the return address has moved to another slot has a new `DW_CFA_offset`.
- `DW_CFA_nop` pads each entry to a multiple of the size of an address.
- A frame started by a message or a reply has no caller: its CIE holds `DW_CFA_undefined` 0, which ends a backtrace.
- A call frame finds its caller through the return address in its slot *r*: its CIE holds `DW_CFA_offset` 0, *r* + 1.

To unwind a call frame, a debugger takes the return address from slot *r*, and looks up the caller's depth at that address. That depth counts the value that the call returns, which is not yet on the stack, so the caller's CFA is the CFA of the called frame plus the caller's depth less one. The chain ends at a frame started by a message or a reply. A continuation shows where it comes from, the handler and the `await` that it continues, through the subprogram that contains it (§8.4).

### 8.7 Faults

Code that the compiler generates aborts a transaction in a few situations, each with an atom that names the kind of failure:

| Kind | Atom | Failure |
|---|---|---|
| 0 | `#assert` | an `assert` whose expression is falsy |
| 1 | `#pattern` | a pattern that does not match in `let`, `for`, `boot` or `test` |
| 2 | `#type_check` | a run-time check of a handler parameter or an `await` reply that fails (grammar §4.10) |
| 3 | `#index` | a list index out of range |
| 4 | `#no_handler` | a message that no handler matches |
| 5 | `#await` | the end of an `else` block of an `await` that neither returns nor aborts |

The reason of such an abort is the pair `kind,site`: the atom of the kind, and the site, which is the ROM address of the instruction that pushes the reason. The pair is a constant in ROM, one for each site, while the instruction that pushes it is one that every abort needs, so a site costs one quad more than a reason that does not name it. uFork hands the reason of every abort to the audit callback of the host ([core.js]). The kind tells what failed in every build, and the site tells failures at different places apart.

In a debug build, a `DW_TAG_UFORK_fault` inside the subprogram of the site maps the site to what failed:

| Attribute | Meaning |
|---|---|
| `DW_AT_low_pc` | the address of the site, that is its ROM pointer times *Q* |
| `DW_AT_UFORK_fault_kind` | the kind, as in the table above |
| `DW_AT_name` | what failed, for display, such as `count <= limit`: its source text, with each run of blanks as one space |

The line table gives the position of the site. A release build gives reasons of the same shape, but has no DWARF in which to look its sites up: to locate the failure, it is reproduced in a debug build, whose sites have other addresses. An abort whose reason the program chooses, `abort e`, keeps that reason, and a debugger finds its site by stopping at aborts.

### 8.8 What a debugger does with it

- It shows the source position of each instruction, from the line table, and the body to which the instruction belongs, from the subprograms and symbols.
- It sets breakpoints at the rows of a line that are marked `is_stmt`, and steps from statement to statement.
- It shows a backtrace and the variables of each frame, from `.debug_frame` and the locations of the variables.
- It shows actors by the behavior that their code is, with named fields, messages with the names of their selectors, records with their fields, and atoms by their names (§8.4).
- It explains the reason of a generated abort: the kind by its atom, the failed expression and its position through the fault entry and the line table (§8.7).
- It can fill the `debugs` and `module_texts` of the uFork debugger: `src` from the file of a row, `start` from its line and column, `end` from its extent, `label` from the subprogram or symbol, and the texts from the file entries, so that the uFork tools show the positions of a Furca program.

## 9. Build profiles

The profile comes from the build environment (`BuildEnv.profile`, grammar §8.8). The compiler records it in the module note of each object (§5.5), and the linker records the profile of the build in the target note of the image (§7.3).

| | Debug | Release |
|---|---|---|
| Purpose | developing: stepping, inspecting, testing | deploying: small and fast |
| Compiler optimizations | only those that keep the debug information exact, such as folding constants and removing code that cannot run | all, such as also inlining functions and dropping variables that are no longer needed |
| Meaning of the program | the same | the same |
| `assert` and run-time type checks | kept | kept |
| Reasons of generated aborts | the pair `kind,site` (§8.7) | the same |
| Unreachable sections | dropped (§6) | dropped |
| Symbols | global symbols, and local symbols for private declarations, in the objects and the image | in the objects only those that linking needs; none in the image |
| Debug information | DWARF with the source texts, in the objects and the image (§8) | none |
| Devices | from the manifest for the profile, which may add the debug device (grammar §8.8) | from the manifest for the profile |

The profile never changes what a program computes, with one consequence of optimizing: optimized code uses fewer cycles and less memory, so a computation near the quota of its sponsor ([sponsor.md]) may run out in a debug build and finish in a release build.

Because a debug build applies only the optimizations that keep its debug information exact, that information is complete: every instruction has its position, and every variable in scope has a location. A release build applies the other optimizations too, and has no debug information that they could spoil.

An image may combine objects of both profiles, such as a library compiled for release and a program compiled for debugging. The target note names the profile of the build. The code of the modules compiled for release has no DWARF, but a debug image keeps their global symbols, so that a debugger can at least name their functions.

Builds are reproducible: the files hold no time stamps and no absolute paths, and the compiler and the linker write sections and symbols in a fixed order, so the same inputs give the same bytes. This keeps build ids stable and lets the build tool cache objects.

## 10. Example

### 10.1 Source

The module `examples.hello`, in the file `examples/hello.furca`, sends a symbol to the debug device:

```furca
import { debug_key: Fixnum } from "https://ufork.org/lib/dev.asm"

boot(caps) {
    let debug is Actor = caps[debug_key]
    send #hello to debug
}
```

### 10.2 Object

A dump of `hello.o` from a debug build for a 32-bit target. The dump writes words in the notation of the source and of [vm.md]: `#instr_t` for the pointer to the reserved quad 11, `+1` for a fixnum, and op-codes and qualifiers by their names. The instructions show one way in which the compiler may translate the module.

```text
ELF header   ELF32, little-endian, ET_REL, machine 0x5546, flags 0
module note  profile debug, examples.hello, furca, furca 0.1.0, the digest of the source

Section                Type       Flags  Size  Content
.group                 GROUP             0x0c  COMDAT #hello: .rodata.#hello, .rela.rodata.#hello
.group                 GROUP             0x0c  COMDAT #pattern: .rodata.#pattern, .rela.rodata.#pattern
.group                 GROUP             0x08  COMDAT #:symbol_t: .rodata.#:symbol_t
.text.boot             PROGBITS   AX     0xc0  q0 to q11
.rela.text.boot        RELA       I      0xa8  14 relocations
.rodata.boot           PROGBITS   A      0x10  the reason of the abort
.rela.rodata.boot      RELA       I      0x18  2 relocations
.rodata.#hello         PROGBITS   AG     0x60  the atom #hello and the 5 pairs of its name
.rela.rodata.#hello    RELA       IG     0x48  6 relocations
.rodata.#pattern       PROGBITS   AG     0x80  the atom #pattern and the 7 pairs of its name
.rela.rodata.#pattern  RELA       IG     0x60  8 relocations
.rodata.#:symbol_t     PROGBITS   AG     0x10  [#type_t, +1, #?, #?]
.note.furca            NOTE                    the module note
.furca.imports         LOPROC+1                module https://ufork.org/lib/dev.asm, src string, no interface
                                               https://ufork.org/lib/dev.asm::debug_key has the type Fixnum
.furca.interface       LOPROC+2                an empty text
.debug_*, .rela.debug_*                        §10.3
.symtab, .strtab, .shstrtab

Symbol                                    Value  Size  Type    Bind    Section
examples.hello::boot                      0x00   0xc0  FUNC    GLOBAL  .text.boot
https://ufork.org/lib/dev.asm::debug_key  0x00   0     NOTYPE  GLOBAL  UND
#hello                                    0x00   0x60  OBJECT  WEAK    .rodata.#hello
#pattern                                  0x00   0x80  OBJECT  WEAK    .rodata.#pattern
#:symbol_t                                0x00   0x10  OBJECT  WEAK    .rodata.#:symbol_t
```

The symbol table also holds the section symbols of `.text.boot`, `.rodata.boot`, `.rodata.#hello` and `.rodata.#pattern`, against which relocations refer to quads of their own module. The sections of quads, with the stack after each instruction:

```text
.text.boot
0x00  q0   [#instr_t, msg, +0, q1]            caps
0x10  q1   [#instr_t, push, debug_key, q2]    caps debug_key
0x20  q2   [#instr_t, dict, get, q3]          debug
0x30  q3   [#instr_t, dup, +1, q4]            debug debug
0x40  q4   [#instr_t, typeq, #actor_t, q5]    debug bool
0x50  q5   [#instr_t, if, q8, q6]             debug
0x60  q6   [#instr_t, push, reason, q7]       debug reason
0x70  q7   [#instr_t, end, abort, #?]
0x80  q8   [#instr_t, push, #hello, q9]       debug #hello
0x90  q9   [#instr_t, roll, +2, q10]          #hello debug
0xa0  q10  [#instr_t, actor, send, q11]
0xb0  q11  [#instr_t, end, commit, #?]

.rodata.boot
0x00  reason  [#pair_t, #pattern, q6, #?]     the reason #pattern,q6
```

The compiler's own translation of the module copies with `pick` and clears the stack before `end commit`; it has 17 instructions and 19 relocations in `.text.boot`, which refer as the table below says. `q6` pushes the reason of the abort, the pair of the kind `#pattern` and the site `q6` (§8.7). In the object, its words are `0B 00 00 00  02 00 00 80  00 00 00 00  00 00 00 00`: `#instr_t`, the op-code +2 of `push`, and two words that relocations fill in. All 14 relocations of `.text.boot` have the type `R_UFORK_VALUE32`:

| Offset | Word | Symbol and addend | Refers to |
|---|---|---|---|
| 0x0c | Z of q0 | `.text.boot` + 0x10 | q1 |
| 0x18 | Y of q1 | `https://ufork.org/lib/dev.asm::debug_key` + 0 | the import |
| 0x1c | Z of q1 | `.text.boot` + 0x20 | q2 |
| 0x2c | Z of q2 | `.text.boot` + 0x30 | q3 |
| 0x3c | Z of q3 | `.text.boot` + 0x40 | q4 |
| 0x4c | Z of q4 | `.text.boot` + 0x50 | q5 |
| 0x58 | Y of q5 | `.text.boot` + 0x80 | q8, where `if` continues when true |
| 0x5c | Z of q5 | `.text.boot` + 0x60 | q6, where `if` continues when false |
| 0x68 | Y of q6 | `.rodata.boot` + 0 | the reason |
| 0x6c | Z of q6 | `.text.boot` + 0x70 | q7 |
| 0x88 | Y of q8 | `#hello` + 0 | the atom |
| 0x8c | Z of q8 | `.text.boot` + 0x90 | q9 |
| 0x9c | Z of q9 | `.text.boot` + 0xa0 | q10 |
| 0xac | Z of q10 | `.text.boot` + 0xb0 | q11 |

The two relocations of `.rodata.boot` fill in its X at 0x04 against `#pattern` + 0 and its Y at 0x08 against `.text.boot` + 0x60, the site. Those of an atom fill in its T against `#:symbol_t`, its X against the first pair of its name, and the Y of each pair but the last against the next pair.

### 10.3 Debug information

The debug information of the 12 instructions of §10.2; the compiler describes its own 17 in the same way, and `compile/tests/lib/dwarf_dump_test.expected` in the Furca repository holds that description. The compilation unit of the module, with addresses relative to `.text.boot`:

```text
DW_TAG_compile_unit
  DW_AT_producer              furca 0.1.0
  DW_AT_language              DW_LANG_UFORK_furca
  DW_AT_name                  examples/hello.furca
  DW_AT_low_pc                0
  DW_AT_ranges                [0x00, 0xc0)
  DW_TAG_subprogram
    DW_AT_name                boot
    DW_AT_linkage_name        examples.hello::boot
    DW_AT_low_pc              0x00
    DW_AT_high_pc             0xc0
    DW_AT_frame_base          DW_OP_call_frame_cfa
    DW_AT_calling_convention  DW_CC_UFORK_message
    DW_AT_decl_file           examples/hello.furca
    DW_AT_decl_line           3
    DW_TAG_formal_parameter
      DW_AT_name              caps
      DW_AT_UFORK_type        [Fixnum: Actor]
      DW_AT_location          DW_OP_reg2
    DW_TAG_variable
      DW_AT_name              debug
      DW_AT_UFORK_type        Actor
      DW_AT_location          [0x80, 0xa0): DW_OP_fbreg -1
                              [0xa0, 0xb0): DW_OP_fbreg -2
    DW_TAG_UFORK_fault
      DW_AT_low_pc            0x60
      DW_AT_UFORK_fault_kind  1
      DW_AT_name              debug is Actor
```

`caps` is the message. `debug` is in slot 0 before q8 and q9, and in slot 1 before q10, after `roll` has moved it to the top.

The line table of `.text.boot`; the source is 148 code points long:

```text
Address  Quads     Line:column  Extent  Flags                  Source text
0x00     q0              4:26        4  is_stmt, prologue_end  caps
0x10     q1              4:31        9                         debug_key
0x20     q2              4:26       15                         caps[debug_key]
0x30     q3 to q7         4:9       14                         debug is Actor
0x80     q8              5:10        6  is_stmt                #hello
0x90     q9, q10          5:5       20                         send #hello to debug
0xb0     q11              6:1        1                         }
0xc0     end of the sequence
```

The frame description of `.text.boot` starts from the CIE of frames started by a message, and follows the depths before q0 to q11, which are 0 1 2 1 2 2 1 2 1 2 2 0:

```text
CIE  version 4, code_alignment_factor 16, data_alignment_factor -1, return_address_register 0
     DW_CFA_def_cfa 1, 0
     DW_CFA_undefined 0
FDE  .text.boot + 0x00, 0xc0 bytes
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 1   q1
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 2   q2
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 1   q3
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 2   q4
     DW_CFA_advance_loc 2  DW_CFA_def_cfa_offset 1   q6
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 2   q7
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 1   q8
     DW_CFA_advance_loc 1  DW_CFA_def_cfa_offset 2   q9
     DW_CFA_advance_loc 2  DW_CFA_def_cfa_offset 0   q11
```

### 10.4 Image

The linker keeps no section of `dev.asm`, nor of the `std.asm` that `dev.asm` imports: the program uses only the constant `debug_key` of `dev.asm`, an absolute symbol whose value is the fixnum 0, the word 0x80000000 ([dev.asm]). The image for a 32-bit target:

| ROM offset | Address | Quads | From |
|---|---|---|---|
| `^0000` to `^000F` | 0x000 | the reserved quads | the linker ([vm.md]) |
| `^0010` | 0x100 | `[#instr_t, dup, +0, ^0011]` | the entry, at `e_entry` |
| `^0011` to `^001C` | 0x110 | q0 to q11, with `debug_key` as `+0`, the reason as `^001D` and `#hello` as `^001E` | `.text.boot` |
| `^001D` | 0x1d0 | `[#pair_t, ^0024, ^0017, #?]`, the reason `#pattern,^0017` | `.rodata.boot` |
| `^001E` to `^0023` | 0x1e0 | `[^002C, ^001F, #?, #?]`, then `[#pair_t, +104, ^0020, #?]` to `[#pair_t, +111, #nil, #?]` | `.rodata.#hello` |
| `^0024` to `^002B` | 0x240 | `[^002C, ^0025, #?, #?]`, then `[#pair_t, +112, ^0026, #?]` to `[#pair_t, +110, #nil, #?]` | `.rodata.#pattern` |
| `^002C` | 0x2c0 | `[#type_t, +1, #?, #?]` | `.rodata.#:symbol_t` |

The image has 45 quads. Its `PT_LOAD` header has the offset 0x80, right after the ELF header and the two program headers, the address 0 and the size 0x2d0, 720 bytes; the notes follow at 0x350. For the FPGA, the segment has 360 bytes at the offset 0x78, and `e_entry` is 0x80 instead of 0x100. For the operating system's machine, with 64-bit words, the ELF header has 64 bytes and each program header 56, so the segment has 1440 bytes, 0x5a0, at the offset 0xc0, the notes follow at 0x660, and `e_entry` is 0x200. The entry quad, and q6 after relocation, in the encodings:

```text
entry, 32-bit little-endian:  0B 00 00 00  16 00 00 80  00 00 00 80  11 00 00 00
entry, 16-bit big-endian:     00 0B  80 16  80 00  00 11
entry, 64-bit little-endian:  0B 00 00 00 00 00 00 00  16 00 00 00 00 00 00 80
                              00 00 00 00 00 00 00 80  11 00 00 00 00 00 00 00
q6, 32-bit little-endian:     0B 00 00 00  02 00 00 80  1D 00 00 00  18 00 00 00
q6, 64-bit little-endian:     0B 00 00 00 00 00 00 00  02 00 00 00 00 00 00 80
                              1D 00 00 00 00 00 00 00  18 00 00 00 00 00 00 00
```

In the debug build, `.symtab` holds `examples.hello::boot` at 0x110 with the size 0xc0, and the DWARF of §10.3 refers to the addresses 0x110 to 0x1d0. `NT_FURCA_DEVICES` lists the key 0 if the manifest names the debug device, and a loader then refuses a machine without it. Otherwise the program boots on such a machine, the pattern fails, and the audit callback of the host receives the reason `^001D`, the pair `#pattern,^0017`. The kind says that a pattern did not match. The site `^0017` has the address 0x170, where the fault entry names `debug is Actor` and the line table gives line 4, column 9 of `examples/hello.furca`, 14 code points long. A release build gives a reason of the same shape, but has no DWARF to explain its site.

## 11. Decisions

The decisions were taken on 2026-12-18: the approach and the open questions of draft 0.1, the machine number, the file extensions and the DWARF vendor codes of draft 0.3, with draft 1.0 the other choices, which were proposals until then, with draft 1.1 the 64-bit word format, on 2026-12-20 with draft 1.2 the details that the first compiler needed, on 2026-12-21 with draft 1.3 the encodings that the emulator needed, on 2026-12-22 with draft 1.4 what the linkers needed, and with draft 1.5 what the debug information needed. The sections above follow the decisions.

| Question | Decision | Where |
|---|---|---|
| DWARF sections (draft 1.5) | Only added to the object, without symbols of their own: inline strings, lists by index, and offsets between the sections that each object writes for itself and the linker rebases. So an object with DWARF equals one without it in all else, so that the DWARF can be checked by leaving it out | §8.1 |
| Tag blocks in DWARF (draft 1.5) | Interface types name the symbol of their tag block in images too, so that debuggers have one rule for images and shared objects | §8.4 |
| Captured variables (draft 1.5) | Described where the compiled code keeps them, on the stack, instead of in the closure | §8.5 |
| Fault kind 5 (draft 1.5) | `#await`, for the end of an `else` block of an `await` | §8.7 |
| Linker (draft 1.4) | Written in Furca and run in `furca-emu`; an earlier image of it, in `seed/`, links it, and it reaches a fixed point when it links itself | §6 |
| Imports by src string (draft 1.6) | The object lies at the path that the URL gives; `furca-assemble` writes it for assembly; a missing one is an error only when something kept needs it | §5.8, §6 |
| RAM pointers and capabilities (draft 1.3) | `0x4…` and `0x6…` with the offset in the low 60, 28 or 12 bits, as uFork's `MUT_RAW` and `OPQ_RAW` and the FPGA's `cap` bit, so that debuggers read RAM of 64-bit machines as the emulator writes it | §4.1 |
| Qualifiers (draft 1.2) | The numbers of uFork's `ufork.js` | §4.1 |
| Symbols of enum cases (draft 1.2) | `E.C.type` for the custom type, `E.C` for the value of a case without fields | §5.2 |
| Interface text (draft 1.2) | Canonical: tokens separated by one space or line break, without comments, bodies that importers do not compile, and the types and initial values of actor fields | §5.7 |
| Constructors of actors (draft 1.7) | The module of an exported actor with fields exports a procedure that makes its behavior value, so that the initial values of the fields stay private | §5.2, §5.7 |
| Inferred return types (draft 1.7) | Written in the interface, so that importing modules need no function bodies | §5.7 |
| Approach | ELF for objects and images, and DWARF version 5 for debug information, rather than uFork's IR or an own container | §1 |
| Optimizations of debug builds | Only those that keep the debug information exact, as GCC's `-Og` does; release builds apply all | §9 |
| Debug information of release builds | None: release objects and images have no DWARF, and no separate debug file exists | §8.1, §9 |
| `assert` in release builds | Kept, like the run-time type checks, so that both profiles compute the same | §9 |
| Reasons of generated aborts | The pair `kind,site`: an atom for the kind of failure and the ROM address of the instruction that pushes the reason, for one more quad per site | §8.7 |
| Machine number | `EM_UFORK` = 0x5546, an unofficial number, and it stays unofficial: Furca is a niche project, so no number is requested from the maintainers of the ELF specification | §3.1 |
| File extensions | `.o` for objects, `.elf` for images | §2 |
| DWARF vendor codes | Four languages, two calling conventions, two tags, five attributes, one operation and one line opcode, with the numbers of §8.2. The numbers were checked on 2026-12-18 against LLVM 23, GCC, binutils, libdwarf and elfutils; two collided and moved to 0xff, the top of their ranges: `DW_OP_UFORK_nth` from 0xeb, which libdwarf knows as `DW_OP_LLVM_extend`, and `DW_LNE_UFORK_set_extent` from 0x80, which GCC, binutils and libdwarf know as `DW_LNE_HP_source_file_correlation` | §8.2 |
| Files | Relocatable objects, one per module, and executable images, one per program and target | §2, §3.1 |
| Word format | Objects and images per word format: 32-bit little-endian for the JavaScript host, the Rust virtual machine and a C emulator, 16-bit big-endian for the FPGA, 64-bit little-endian in 64-bit ELF files for the virtual machine of the operating system; the `Vm` of the target decides | §2, §3.1, §4.1 |
| Flags | `EF_UFORK_WORD16` in `e_flags` for targets with 16-bit words | §3.1 |
| Addresses | Bytes: the quad *q* is at *q* × *Q*, and a ROM pointer is an address divided by *Q* | §3.2 |
| Processor-specific numbers | Two section types, a symbol type, a section index and three note types | §3.3 |
| Relocations | `Elf32_Rela`, or `Elf64_Rela` in 64-bit ELF files, with value, tag and plain relocations for each word width; the compiler writes fixnums and the reserved quads directly | §4 |
| Sections | A `.text` and a `.rodata` section for each top-level declaration | §5.1 |
| Symbol names | `module::name`, the module being a package path or an absolute src; local symbols for private declarations in debug builds only | §5.2 |
| Export names | Declarations under their names, methods as `T.m`, enum cases as `E.C`, protocols as their tag blocks `P#tags` | §5.2 |
| Tag blocks | Symbols of the type `STT_UFORK_TAGS`, placed by the linker like common symbols or fixed by `at` as absolute symbols; placed by name before garbage collection, so that debug and release images share their tags | §5.3, §6 |
| Atoms | A COMDAT group for each atom and one for `symbol_t`, with weak symbols | §5.4 |
| Module note | Profile, name, language, producer and the digest of the source | §5.5 |
| Imports | A section with the imported modules and their interface hashes, the types of imported names, and aliases | §5.6 |
| Interface | Furca text of the exported declarations and of the bodies of mixins and default members, with a hash that importers record | §5.7 |
| Other uFork languages | The build tool converts their IR into objects | §5.8 |
| Import cycles | Rejected | §6 |
| Unreachable code | Garbage collection of sections from the root in both profiles; the root is `boot`, or the `boot` of a harness for a test image; tombstones in the DWARF of dropped sections | §6 |
| Merging equal quads | Never, so that `==` means the same in every build | §6 |
| Layout | The reserved quads, the entry at `^0010`, then the kept sections in import order, each object's sections in their order | §6 |
| Image | One `PT_LOAD` segment that is the ROM, and a `PT_NOTE`; loaders read nothing but the headers and the notes | §7.1, §7.4 |
| Build id | A SHA-256 digest of the byte order, machine, flags, Furca notes and segment, which `strip` keeps | §7.3 |
| Target and devices | Notes with the machine, the profile, the ROM capacity and the keys of the devices that the program needs, which loaders check | §7.3 |
| DWARF | Version 5, 32-bit format, one compilation unit per module | §8.1 |
| uFork in DWARF | Byte addresses for code, registers for `ip`, `sp`, `msg`, `self` and `state`, and stack addresses that count items | §8.2 |
| Line table | Columns and extents in code points, statements, prologue ends, package-relative paths, and the source texts embedded | §8.3 |
| Declarations | Class types for actors and behaviors, structure types for records and enum cases, interface types for protocols, and Furca types as strings | §8.4 |
| Frames | Standard call frame information with the depth of the stack as the offset of the CFA | §8.6 |
| Kinds of generated aborts | The atoms `#assert`, `#pattern`, `#type_check`, `#index` and `#no_handler` | §8.7 |
| Reproducibility | No time stamps, no absolute paths, and a fixed order of sections and symbols | §9 |
