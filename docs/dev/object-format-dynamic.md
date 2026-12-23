# Furca object format, addendum A: shared objects

Status: draft 0.4 (2026-12-22). Draft 0.4 names the linker that implements §9 and records what implementing it made precise (§9, §13.1). Extends draft 1.5 of the [Furca object format](object-format.md), which this document calls the base format and cites as "base §n". Like the base format, it is written against the uFork sources at commit `9401339` (2026-12-09), draft 1.1 of the [Furca grammar](grammar.md), the [ELF specification][elf] and version 5 of [DWARF][dwarf].

The base format links each program statically into one image that a uFork virtual machine boots (base §6, §7). This addendum defines shared objects, ELF files of the type `ET_DYN`, for an operating system that hosts one uFork virtual machine with a JIT compiler and loads programs and libraries into it while it runs. Base §2 lists such loading as out of scope; this addendum takes it in. Everything that it does not change stays as the base format defines it. §13 records the decisions and the proposals that are still open.

## Contents

1. [Design basis](#1-design-basis)
2. [Overview](#2-overview)
3. [ELF conventions](#3-elf-conventions)
4. [Segments](#4-segments)
5. [Dynamic section](#5-dynamic-section)
6. [Dynamic symbols](#6-dynamic-symbols)
7. [Dynamic relocations](#7-dynamic-relocations)
8. [Furca tables](#8-furca-tables)
9. [Link editing](#9-link-editing)
10. [Loading](#10-loading)
11. [JIT compilation and debugging](#11-jit-compilation-and-debugging)
12. [Example](#12-example)
13. [Decisions and open proposals](#13-decisions-and-open-proposals)

[elf]: https://gabi.xinuos.com/
[dwarf]: https://dwarfstd.org/
[vm.md]: https://github.com/organix/uFork/blob/main/docs/vm.md
[boot.md]: https://github.com/organix/uFork/blob/main/docs/boot.md
[dev.asm]: https://github.com/organix/uFork/blob/main/lib/dev.asm

## 1. Design basis

The operating system does not exist yet. The table lists what this addendum assumes about it, and what follows for the format. The assumptions are marked with *A*.

| Fact or assumption | Consequence for the format |
|---|---|
| *A*: the operating system runs natively on a host and hosts one uFork virtual machine, in which all its programs run as actors. A JIT compiler translates quads into native code. | Programs and libraries are loaded into the ROM of one machine and share it. A library that several programs use is in ROM once (§10.1). |
| A quad holds absolute ROM pointers, and uFork has no instruction that adds an offset to a pointer ([vm.md]). Code cannot be position independent. | The loader writes the final pointers into the quads before anything runs them: a text relocation of each pointer, in ELF terms (§7). |
| ROM is immutable to the programs that run on the machine ([vm.md]). | The loader binds every symbol when it loads, and then seals the range. There is no lazy binding, and no PLT or GOT (§5, §10.1). |
| A ROM pointer is told from a fixnum and a RAM pointer by its top bits ([vm.md]), so a garbage collector that walks RAM sees every ROM pointer that RAM holds. | The machine unloads a file when its garbage collector finds that nothing points into its ROM any more, and no loaded file needs it (§10.2). |
| *A*: the ROM of the machine is large. The operating system's machine `Vm.Os` has 64-bit words, whose ROM pointers reach 2^60 quads (base §4.1, grammar §8.8). | Shared objects are made for 64-bit and 32-bit words, whose word size is the address size of the ELF class, as `DT_RELR` needs; not for 16-bit words (§3.1, §7). |
| An atom is one quad per name, and `==` compares by identity (grammar §4.8, §7). Static linking keeps one copy of each atom per program (base §5.4). | Atoms are one quad per name for the whole machine. The loader makes them, so that two programs see the same atom as the same quad (§6.3). |
| Tags are fixnums from tag blocks that the static linker places for one program (base §5.3, §6). | The loader places the tag blocks for the whole machine, in a range of fixnums that blocks fixed by `at` do not use (§6.2). |
| A record type, an actor behavior or a constant is identified by its quad, so two copies of one module make two types that `is` and `==` tell apart. | A module is in the machine once, and the loader refuses a second object that defines it (§10.1, P6). |
| An importer depends on the interface of the module that it imports, including bodies of mixins and default members that it compiled into its own code (base §5.7). | The interface hash is the compatibility check between a program and its libraries; ELF symbol versioning is not used (§8, P7). |
| *A*: the operating system starts a program by creating its bootstrap actor and sending it the capabilities that the program may use, as the processor does at boot ([boot.md]). | A program has an entry, its `boot`, and the device note of the base format (§4.2). |

## 2. Overview

```text
cell.furca  --compile--> cell.o  --link-shared--> examples.cell.so    the library, ET_DYN
main.furca  --compile--> main.o  --link--------> blinker.elf          the program, ET_DYN with DF_1_PIE
                                        ^
                       examples.cell.so-+  (resolves imports, is not copied)
```

The addendum adds two kinds of files to those of base §2:

| Kind | ELF type | Extension | Written by | Read by | Content |
|---|---|---|---|---|---|
| shared library | `ET_DYN` | `.so` | the linker, for a `Product.Library` (grammar §8.8) | the linker, the compiler, the loader of the operating system, the debugger | the modules of one library product: their ROM as a segment linked at address 0, the dynamic symbols and relocations, the modules that it defines and needs, their interfaces and, in debug builds, symbols and DWARF |
| dynamic program | `ET_DYN` with the flag `DF_1_PIE` | `.elf` | the linker, for a `Product.Program` whose target is the operating system | the loader of the operating system, the debugger | as a shared library, with an entry and the device note |

The objects of base §5 are unchanged: one compiler output serves static and dynamic linking. The images of base §7 stay the format for machines that run one program, such as the FPGA and the playground.

## 3. ELF conventions

### 3.1 Header

| Field | Shared library | Dynamic program |
|---|---|---|
| `EI_OSABI`, `e_machine` | as base §3.1 | the same |
| `EI_CLASS` | `ELFCLASS64` for 64-bit words, `ELFCLASS32` for 32-bit words (base §3.1) | the same |
| `EI_DATA` | `ELFDATA2LSB` | the same |
| `e_type` | `ET_DYN` | the same |
| `e_flags` | 0: shared objects never have 16-bit words | the same |
| `e_entry` | 0 | the address of the first instruction of the root, the program's `boot`, relative to the link address 0 |

A loader tells a program from a library by `DF_1_PIE` in `DT_FLAGS_1` (§5), not by `e_entry`, which may be 0 in a program whose `boot` comes first.

### 3.2 Addresses

A shared object is linked at address 0: the quad at ROM offset *q* of the file has the address *q* × *Q*, as in base §3.2, where *Q* is 32 for 64-bit words and 16 for 32-bit words. The loader places the ROM of the file at the ROM offset *B* of the machine, its base, a number of quads. A ROM pointer to the quad *q* of the file becomes *B* + *q*. *B* is never below 16, so that the reserved quads stay where they are; words that point to them are the same in every file and are never relocated (base §4.1).

### 3.3 Processor-specific values

This addendum adds to the values of base §3.3:

| Kind | Name | Value | Meaning |
|---|---|---|---|
| symbol type | `STT_UFORK_ATOM` | 14 | an atom that the loader provides (§6.3) |
| section type | `SHT_UFORK_MODULES` | 0x70000003 | the modules that a shared object defines (§8.1) |
| section type | `SHT_UFORK_NEEDED` | 0x70000004 | the modules that a shared object imports from libraries (§8.2) |
| relocation types | `R_UFORK_RELATIVE32`, `R_UFORK_RELATIVE64` | 9, 10 | §7 |
| dynamic tag | `DT_UFORK_MODULES`, `DT_UFORK_MODULESSZ` | 0x70000001, 0x70000002 | the address and size of `.furca.modules` |
| dynamic tag | `DT_UFORK_NEEDED`, `DT_UFORK_NEEDEDSZ` | 0x70000003, 0x70000004 | the address and size of `.furca.needed` |

The target note `NT_FURCA_TARGET` (base §7.3) gets the machine 3, `Os`, the case `Os` of the grammar's `Vm` (grammar §8.8), and has the ROM capacity 0: the loader, not the linker, checks that the ROM has room.

## 4. Segments

### 4.1 Program headers

| Header | Flags | Content |
|---|---|---|
| `PT_LOAD` | `PF_R`, `PF_X` | the ROM of the file, from address 0, as in base §7.1. The section `.rom` covers it. |
| `PT_LOAD` | `PF_R` | the tables that the loader reads: `.dynsym`, `.dynstr`, `.hash`, `.rela.dyn`, `.relr.dyn`, `.furca.modules`, `.furca.needed` and `.dynamic`, at addresses above the ROM, aligned to *Q* |
| `PT_DYNAMIC` | `PF_R` | the section `.dynamic` (§5) |
| `PT_NOTE` | `PF_R` | `.note.gnu.build-id` and `.note.furca` |

The rule that tells the two loadable segments apart: the segment with `PF_X` is ROM, which the loader copies into the machine; the other one is for the loader alone and never enters the machine. Its addresses only serve to make the dynamic section's pointers valid ELF addresses, so that `readelf -d` and other generic tools follow them.

Unlike an image, the ROM of a shared object holds neither the reserved quads nor the entry quad at `^0010` (base §6 step 6): the machine owns those.

### 4.2 Sections

Besides the sections of the two segments, a shared object holds sections that are not loaded:

| Section | Type | Content |
|---|---|---|
| `.furca.interface.`*module* | `SHT_UFORK_INTERFACE` | the interface of each module that the file defines, as base §5.7 defines it, so that the compiler compiles importers against the file alone |
| `.note.gnu.build-id`, `.note.furca` | `SHT_NOTE` | as base §7.3; a program has `NT_FURCA_DEVICES`, a library does not |
| `.symtab`, `.strtab`, `.debug_*` | | in debug builds only, as base §7.1 |

The build id is the digest of base §7.3, taken over `EI_DATA`, `e_machine`, `e_flags`, `e_type` and `e_entry`, the descriptors of the Furca notes, and both loadable segments: what runs depends on the relocations and symbols too.

## 5. Dynamic section

| Tag | Value | Meaning |
|---|---|---|
| `DT_NEEDED` | the name of a library | one for each library from which the file imports, in the order of the imports (§9) |
| `DT_SONAME` | the library's name | libraries only: the `name` of its `Product.Library` |
| `DT_HASH` | address | the hash table of `.dynsym`, as the gABI defines it |
| `DT_SYMTAB`, `DT_SYMENT`, `DT_STRTAB`, `DT_STRSZ` | | the dynamic symbols and their names (§6) |
| `DT_RELA`, `DT_RELASZ`, `DT_RELAENT` | | the relocations against symbols (§7) |
| `DT_RELR`, `DT_RELRSZ`, `DT_RELRENT` | | the relative relocations, compressed (§7) |
| `DT_FLAGS` | `DF_BIND_NOW` \| `DF_TEXTREL` | all symbols are bound at load, and the relocations write into the segment that runs |
| `DT_FLAGS_1` | `DF_1_NOW`, and `DF_1_PIE` for a program | |
| `DT_UFORK_MODULES`, `DT_UFORK_MODULESSZ` | | §8.1 |
| `DT_UFORK_NEEDED`, `DT_UFORK_NEEDEDSZ` | | §8.2 |
| `DT_NULL` | 0 | the end |

The loader searches for needed libraries where the operating system says, by their names; the format does not fix a search path. There is no `DT_INIT` or `DT_FINI`: nothing runs at load, and ROM needs no initialization.

## 6. Dynamic symbols

### 6.1 Exports and imports

`.dynsym` holds the symbols through which shared objects meet at load time. Its names are those of base §5.2, such as `examples.cell::Cell`. Module names are unique in the machine (§10.1), so the names form one flat name space, and the loader looks a name up in the whole machine, without a search order and without interposition.

| Symbol | Binding | Type | Section index | Value |
|---|---|---|---|---|
| export that is code or data in ROM | `GLOBAL` | `FUNC` or `OBJECT` | the index of `.rom` | its address, relative to 0 |
| export whose value is a fixnum or a reserved quad | `GLOBAL` | `OBJECT` | `SHN_ABS` | the word of the target |
| name imported from a library | `GLOBAL` | `NOTYPE` | `SHN_UNDEF` | 0 |
| tag block | §6.2 | `STT_UFORK_TAGS` | §6.2 | §6.2 |
| atom, `#:symbol_t` | `GLOBAL` | `STT_UFORK_ATOM` | `SHN_UNDEF` | 0 |

A library exports every global symbol of the modules that its product lists, the hidden exports of base §5.2 included: code that importers compiled from mixins and default members refers to them. In `.dynsym` they have the visibility `STV_DEFAULT`, because an ELF symbol with `STV_HIDDEN` is not visible outside its file; that importers may not name them in source remains recorded in the interface. A program exports nothing.

### 6.2 Tag blocks

Tag blocks keep the form of base §5.3, but the loader, not the linker, places them:

- A block that the file owns has the binding `GLOBAL` if other files use it, such as the block `P#tags` of an exported protocol, and `LOCAL` otherwise, such as the private labels of an actor. Both are in `.dynsym`, because the loader places both. A block placed at load has the section index `SHN_UFORK_TAGS` and the value 0.
- A block that `at` fixes is absolute, as in base §5.3: `SHN_ABS`, with its base as the value. Its base must be below 2^29.
- A file that uses another file's block has an undefined `NOTYPE` symbol for it, as for any other import.

The loader places each block at the lowest base from 2^29 upward at which it overlaps no block in the machine. Blocks fixed by `at` below 2^29 and blocks placed at load can therefore never collide, whatever order the files are loaded in; fixed blocks that overlap each other are a load error. The 32-bit fixnums reach 2^30 − 1 (base §4.1), which leaves 2^29 tags to place; 64-bit fixnums reach 2^62 − 1. The split is the same for both, so that tags fixed by `at` mean the same in every word format.

A consequence: unlike in a static image, the tags of a block placed at load can differ from one boot to the next. A message recorded in one run is decoded with the load map of the same run (§11.2).

The tags of an unloaded file are not given out again until the machine restarts (§10.2). Tags are fixnums, which the garbage collector cannot tell from other numbers, so an old tag could still sit in RAM; with 2^29 tags to place, the machine does not need to reuse them.

### 6.3 Atoms

A shared object carries no atom quads and no `#:symbol_t`. The compiler's objects still hold them in COMDAT groups (base §5.4); the linker drops those groups and replaces each atom symbol by an undefined symbol of the type `STT_UFORK_ATOM` with the same name, such as `#hello` (§9).

The loader keeps one table of atoms for the machine. For an atom symbol that it does not know yet, it makes the quads of base §5.4, the quad `[symbol_t, name, #?, #?]` followed by the pairs of the name, in ROM of its own, and enters it in the table. It makes `#:symbol_t`, `[#type_t, +1, #?, #?]`, once, the same way. The name of an atom is the name of its symbol without the `#`, so the loader needs nothing else. Every file then refers to the same quad for the same atom, and `==` on atoms works between all programs of the machine. Atoms stay when the files that made them are unloaded (§10.2): they are small, and any program may meet them again.

## 7. Dynamic relocations

The linker resolves everything it can (§9). What is left for the loader are two kinds of relocation:

| Type | Value | In | Computation | Checks |
|---|---|---|---|---|
| `R_UFORK_RELATIVE32`, `R_UFORK_RELATIVE64` | 9, 10 | `.relr.dyn`, or `.rela.dyn` with *A* | the word plus *B*: a ROM pointer of the file becomes one of the machine. In `.rela.dyn` the word is *B* + *A* / *Q* | the result is a ROM pointer of the target (base §4.1) |
| `R_UFORK_VALUE32`, `R_UFORK_VALUE64` | 1, 6 | `.rela.dyn` | as base §4.2, with *S* the value of an exported symbol in the machine: *B'* + its address / *Q* for a symbol of another file with the base *B'*, its word for an absolute symbol, the ROM pointer of its quad for an atom | as base §4.2 |
| `R_UFORK_TAG32`, `R_UFORK_TAG64` | 2, 7 | `.rela.dyn` | as base §4.2, with *S* the base that the loader gave the block | as base §4.2 |

The relocations of 32-bit files have the types ending in 32, those of 64-bit files the types ending in 64.

The relative relocations are by far the most frequent, because nearly every quad points to the next one in its Z field. They are written in the compact `DT_RELR` form of the gABI, in which one entry of the size of an address describes up to 31 relocated words in a 32-bit file and up to 63 in a 64-bit file. `DT_RELR` relocates words of the size of an address, which are the words of uFork in both classes; this is why shared objects have no 16-bit format. The gABI defines a relocation in `.relr.dyn` as the processor's relative relocation, which is `R_UFORK_RELATIVE32` or `R_UFORK_RELATIVE64` here. For this, the word at a relative relocation holds the ROM pointer relative to address 0, so the loader only has to add *B*. A relative relocation in `.rela.dyn` is allowed, but the linker writes none. The example in §12 has 13 relative relocations in two entries of `.relr.dyn`, 16 bytes, where `.rela.dyn` would need 312.

A relocation in `.rela.dyn` has the word 0 in the segment, as in objects (base §4.1).

## 8. Furca tables

### 8.1 Modules

`.furca.modules` lists the modules that the file defines, so that the loader can enforce that each module is in the machine once, and check the interfaces that importers expect:

| Field | Type | Meaning |
|---|---|---|
| modules | `vec(module)` | the modules of the file |

| Entry | Field | Type | Meaning |
|---|---|---|---|
| module | name | `str` | the name of the module (base §5.2) |
| module | interface | `hash` | the hash of its interface (base §5.7), all zeros for a module converted from another language (base §5.8) |
| module | exported | `u8` | 1 if the library product lists it, 0 if it is a private module of the file |

### 8.2 Needed modules

`.furca.needed` lists the modules that the file imports from libraries, with the interfaces against which it was compiled:

| Entry | Field | Type | Meaning |
|---|---|---|---|
| needed | name | `str` | the name of the module |
| needed | library | `uleb` | the position of its library among the `DT_NEEDED` entries, from 0 |
| needed | interface | `hash` | the interface hash that the importer recorded (base §5.6) |

The loader checks each entry against the `.furca.modules` of the library: the module must be exported, and the hashes must be equal. The interface includes the bodies of mixins and default members that importers compile into their own code (base §5.7), so an equal hash means that the importer's copies of those bodies match the library. A library that changes an interface makes programs that use the old one fail to load, rather than run with stale code.

## 9. Link editing

The linker makes a shared object from objects and from other shared objects, following base §6 with these changes:

1. **Collect.** It collects objects as in base §6 step 1, but stops at a module that a shared object among its inputs defines: that module is not copied, and its library becomes a `DT_NEEDED` entry and the modules imported from it entries of `.furca.needed`. The type and interface checks of base §6 steps 2 and 8 use the interfaces of the shared object.
2. **Resolve symbols.** Names of modules in the file resolve as in base §6. Names of modules in libraries become undefined dynamic symbols, except absolute symbols such as `debug_key` of [dev.asm], whose words the linker writes directly. Each atom group is dropped and its symbol becomes an undefined `STT_UFORK_ATOM` (§6.3).
3. **Place tags.** Not done: the loader places the blocks (§6.2).
4. **Collect garbage.** The roots are the program's `boot` for a program, and all exports of the listed modules for a library: a library cannot know which exports its users need.
5. **Lay out.** The ROM starts at address 0 with the kept sections, in the order of base §6 step 6, without reserved quads or entry quad.
6. **Relocate.** A reference into the file's own ROM becomes a relative relocation, with the ROM pointer relative to 0 in the word. A reference to an atom, to a symbol of a library or to a tag block becomes a relocation in `.rela.dyn`. All other words are final.
7. **Write.** It writes the two segments, the dynamic section, the Furca tables, the interfaces of the defined modules, the notes and, in a debug build, `.symtab` and the DWARF.

A library built from the same objects is the same in debug and release builds except for the symbols and DWARF of base §9, and for what follows from them: the profile in the target note, the build id, and the names of `.shstrtab`. The dynamic symbols, the interfaces and the Furca tables are kept in release builds, because linking and loading need them.

**Implementation.** The linker in Furca, in `link/` of the Furca repository (base §6), links programs and libraries for the targets `os` and `rust`. A request with `kind program` or `kind library` and one `library` line for each shared object among its inputs asks for one (`link/README.md`). Implementing it fixed these points:

- **The modules of a file** (§8.1) are those with a kept section, the listed modules of a library, and those that own a tag block that the kept sections use. A module of absolute symbols alone, such as `ufork.dev`, is copied into every file that uses it, as into images, and is not listed: it has no quad and no tag that two copies could make differ. This is why §12 lists only `examples.hello`.
- **`DT_NEEDED`** names, with their `DT_SONAME`, the libraries from which the file imports, in the order of its imports. `.furca.needed` lists the imported modules in the same order. A library among the inputs that the file does not use gets no entry. A module defined by two libraries, a module both linked and defined by a library, and an import of a module that its library does not export are errors.
- **Relocations.** Every relative relocation is in `.relr.dyn`, and `.rela.dyn` holds only relocations against symbols. Every reference to a tag block goes to `.rela.dyn` against the block's symbol, also for a block fixed by `at`, whose symbol is then `SHN_ABS`, so that the loader checks every block for overlaps. A program's tag blocks are `LOCAL`, because a program exports nothing.
- **Atoms** are the names that begin with `#`. A reference to `#:symbol_t` is an error: the loader makes it, but no file defines it (§6.3).
- **Tables.** `.rela.dyn`, `.relr.dyn` and `.furca.needed`, and their dynamic tags, are left out when they would be empty. `.hash` has a single bucket. A library whose modules define nothing in a section has an empty ROM.
- **Checks.** The checks of base §6 step 8 run on the ROM as the loader would place it at the base 16, with `.relr.dyn` applied and the words of `.rela.dyn` still 0. `rom` is refused for a shared object, because the loader checks its room.

## 10. Loading and unloading

### 10.1 Loading

The loader of the operating system loads a program, with the libraries that it needs, as follows. Nothing runs while it loads.

1. **Check.** It checks the header against §3.1 and the target note, and for a program the devices of `NT_FURCA_DEVICES` against what the operating system grants it (base §7.3).
2. **Reuse.** A file whose build id is already loaded is not loaded again: a second program instance, or a library that two programs use, shares its ROM. Loading is idempotent.
3. **Load libraries.** It loads the libraries of `DT_NEEDED` first, recursively and depth first. A cycle of libraries is an error, as a cycle of imports is (base §6).
4. **Check modules.** No module of `.furca.modules` may be in the machine already, from another file. Each entry of `.furca.needed` must match an exported module of its library, with the same interface hash (§8.2).
5. **Allocate.** It chooses the base *B*: a free range of ROM as large as the ROM segment.
6. **Copy.** It copies the ROM segment to *B*.
7. **Place tags and make atoms.** It places the file's tag blocks (§6.2) and makes the atoms that the machine does not have yet (§6.3).
8. **Relocate.** It applies `.relr.dyn`, then `.rela.dyn`, resolving every undefined symbol in the machine. An undefined symbol that nothing defines is an error. A symbol of `STT_UFORK_TAGS` must resolve to a tag block, and an atom to an atom.
9. **Seal.** It marks the range from *B* immutable, records the file in the load map (§11.2), and hands the range to the JIT compiler.
10. **Start.** For a program, it creates the program's bootstrap actor with the behavior at *B* + `e_entry` / *Q* and sends it the dictionary of the capabilities that the program may use, as the processor does at boot ([boot.md]).

If a step fails, the loader frees what it allocated for the file and refuses the program; ROM of the file that no code has seen can be reused.

### 10.2 Unloading

The machine unloads a file when nothing can reach its ROM any more. A file is unreachable when all of these hold:

- **No file needs it.** No loaded file has it among its `DT_NEEDED` entries. ROM of one file points into ROM of another only through the relocations of §7, so the `DT_NEEDED` entries are the complete list of such references; files are unloaded after the files that need them, in the reverse order of loading.
- **RAM does not point into it.** The garbage collector of the machine, when it marks RAM, records each ROM pointer that it finds in a field of a quad: the behaviors of actors, the instruction pointers of continuations, and the data of messages and states. A file into whose range no such pointer falls is free. Words that the host keeps for the machine, such as the events that a device has yet to deliver, count as RAM. A ROM pointer is recognized by its top bits ([vm.md]), so the collector needs no help from the format, only the ranges of the load map (§11.2).
- **No program instance runs from it.** For a program, the operating system holds no bootstrap actor or other actor of it. This follows from the previous rule, since an actor's behavior is a ROM pointer, and needs no check of its own.
- **Nothing is running.** The machine unloads between events, when no transaction is open and no native code of the JIT compiler is on the host's stack.

To unload a file, the machine removes it from the load map, tells the JIT compiler to drop the native code of its range, and frees the range for later loads. Its tag blocks and the atoms that it caused stay (§6.2, §6.3). A debugger that holds addresses in the range learns from the load map that the file is gone.

The rule is conservative in one place: the collector keeps a file alive for any word in RAM that is a ROM pointer into its range, even one that the program will never use again. It is never wrong in the other direction, because a program cannot make a ROM pointer from a fixnum: the `alu` instructions take fixnums only, and no instruction converts a fixnum into a pointer ([vm.md]).

The loader checks less than the static linker. It trusts that files passed base §6 step 8 when they were linked; checking at load what crosses files, such as the type of a constant from a library, is left to the interface hashes.

## 11. JIT compilation and debugging

### 11.1 JIT compilation

The format gives the JIT compiler these guarantees:

- After step 9 of §10.1, a range of ROM never changes while it is loaded, so native code compiled from it stays valid until the file is unloaded, when the machine tells the JIT compiler to drop it (§10.2).
- Every instruction is a quad whose T field is `#instr_t` (base §4.1); the JIT compiler finds the instructions without a table. The `FUNC` symbols of `.dynsym` name entries that other files call, a hint of where to compile first.
- Native code that holds a ROM pointer into another file keeps no file alive by itself: that file is among the `DT_NEEDED` entries of the file that the code was compiled from (§10.2).
- The native code depends on the quads with their final pointers, so a cache of compiled code is keyed by the build id and the base *B*. A loader that places a file at the same base on every boot, for example in the order of a fixed list of preloaded libraries, can reuse cached code across restarts.

How the JIT compiler translates quads, and when, is outside the format.

### 11.2 Load map

DWARF and symbols of a shared object use addresses relative to 0, as an object's do after linking. A debugger maps them with the load map that the machine keeps and offers through its debug interface. The garbage collector uses its ranges to find the files that RAM still points into (§10.2):

| Field | Meaning |
|---|---|
| name | `DT_SONAME` for a library, the program's name for a program |
| build id | the build id of the file, with which the debugger finds the debug file of the same build |
| base | *B*, so that the debugger adds *B* × *Q* to the file's addresses |
| size | the size of the ROM segment in quads |
| tags | the base of each tag block that the loader placed, by symbol name |

The atoms need no entry: their quads hold their names.

### 11.3 Debug information

DWARF stays as in base §8, with two changes:

- **Addresses.** All addresses are relative to 0, and the debugger adds *B* × *Q*. The site of a generated abort, the second item of the pair `kind,site` (base §8.7), is a ROM pointer of the machine: the debugger finds the file whose range contains it, and subtracts *B*.
- **Tags.** The tags of a block placed at load are not known when the file is linked. `DW_AT_UFORK_tag` holds the position of the tag in its block, and the `DW_TAG_interface_type` of the block gets `DW_AT_linkage_name` with the name of the block's symbol, such as `examples.cell::Cell#tags`; the debugger adds the base from the load map. Blocks fixed by `at` are described the same way, although their bases are known, so that the debugger has one rule.

## 12. Example

The program `examples.hello` of base §10, linked for the operating system as a dynamic program. `dev.asm` contributes only the absolute symbol `debug_key`, so the linker writes its word, and the program needs no library.

```text
ELF header      ELF64, little-endian, ET_DYN, machine 0x5546, flags 0, entry 0x000
Program headers PT_LOAD R+X  ROM, vaddr 0x000, 0x1a0 bytes
                PT_LOAD R    loader tables, vaddr 0x1a0
                PT_DYNAMIC, PT_NOTE
Dynamic         DT_HASH, DT_SYMTAB, DT_STRTAB, DT_STRSZ, DT_SYMENT,
                DT_RELA, DT_RELASZ 48, DT_RELAENT 24,
                DT_RELR, DT_RELRSZ 16, DT_RELRENT 8,
                DT_FLAGS BIND_NOW TEXTREL, DT_FLAGS_1 NOW PIE,
                DT_UFORK_MODULES, DT_UFORK_MODULESSZ, DT_NULL
Notes           build id; target Os, debug, capacity 0; devices 0

ROM     Quads    From
0x000   q0..q11  .text.boot, as in base §10.2, with debug_key as +0
0x180   q12      .rodata.boot, the reason [#pair_t, #pattern, q6, #?]

.dynsym         #hello    STT_UFORK_ATOM  GLOBAL  UND
                #pattern  STT_UFORK_ATOM  GLOBAL  UND
.rela.dyn       0x110  R_UFORK_VALUE64  #hello    + 0   Y of q8
                0x188  R_UFORK_VALUE64  #pattern  + 0   X of the reason
.relr.dyn       0x0000000000000018  0x0000811101991111
.furca.modules  examples.hello, interface hash of an empty text, not exported
.furca.needed   none, and no DT_NEEDED
```

The ROM is the 12 quads of `.text.boot` and the reason: 13 quads of 32 bytes, 0x1a0 bytes, where the static image of base §10.4 needs 45 quads with the reserved quads, the entry quad and the atoms. `e_entry` is 0, because `boot` comes first; `DF_1_PIE` marks the file as a program.

`.relr.dyn` describes the 13 relative relocations in two entries. The address entry 0x18 relocates the Z of q0. The bitmap 0x0000811101991111 covers the 63 words from 0x20 and relocates the other twelve, with its bits 4, 8, 12, 16, 19, 20, 23 and 24 the Z fields of q1 to q4 at 0x38 to 0x98, the Y and Z of q5 at 0xb0 and 0xb8, and the Y and Z of q6 at 0xd0 and 0xd8; with its bits 32, 36 and 40 the Z fields of q8 to q10 at 0x118, 0x138 and 0x158; and with its bit 47 the site in the reason at 0x190. In the segment, the Z of q0 holds 1, the pointer to q1 relative to 0.

With 32-bit words (§3.1), the same program has an `ELF32` header, 0xd0 bytes of ROM, the relocations `R_UFORK_VALUE32` at 0x88 and 0xc4, and three entries in `.relr.dyn`, because a 32-bit bitmap covers only 31 words: `0x0000000c  0x01991111  0x00010223`.

Loaded at the base *B* = `^1000`, with `#hello` already in the machine at `^0420`, and `#pattern` made by the loader at `^100D`, right after the program's 13 quads:

```text
q0 at ^1000:  [#instr_t, msg, +0, ^1001]            Z: 1 + B
q6 at ^1006:  [#instr_t, push, ^100C, ^1007]       the reason at ^100C
q8 at ^1008:  [#instr_t, push, ^0420, ^1009]       the atom #hello of the machine
reason ^100C: [#pair_t, ^100D, ^1006, #?]           #pattern, site ^1006
```

The ROM pointers are the same with either word width. The operating system then creates the bootstrap actor with the behavior `^1000`. If the pattern fails, the audit callback receives the reason `^100C`; the debugger finds `^1006` in the range of `examples.hello`, subtracts the base, and looks up the site q6, the address 6 × *Q*, in the DWARF, as in base §10.4.

## 13. Decisions and open proposals

### 13.1 Decisions

Taken on 2026-12-18, and on 2026-12-22 with draft 0.4:

| Question | Decision | Where |
|---|---|---|
| Tags | The loader places blocks from 2^29 upward; `at` bases must be below 2^29. The tags of unloaded files are not reused until the machine restarts | §6.2 |
| Target | The case `Os` in the grammar's `enum Vm` (grammar §8.8), and the machine 3 in the target note (base §7.3) | §3.3 |
| Unloading | The machine unloads a file when no loaded file needs it and its garbage collector finds no ROM pointer into its range; atoms and tags stay until the machine restarts | §10.2 |
| Linker (draft 0.4) | The linker in Furca implements §9, with the points of its implementation note; the golden program of §12 and runs in `furca-emu` check it, as no second linker writes shared objects | §9 |
| Word formats | Shared objects for 64-bit and 32-bit words, not for 16-bit words; `Vm.Os` has 64-bit words, and base draft 1.1 defines the 64-bit word format for objects and images too | §1, §3.1, §7 |

### 13.2 Open proposals

The design above follows these proposals, which are not decided yet:

| # | Question | Proposal | Where |
|---|---|---|---|
| P2 | Programs | Dynamic programs are `ET_DYN` with `DF_1_PIE`, like position-independent executables; static images stay for single-program machines | §2, §3.1 |
| P3 | Binding | Eager binding and text relocations into ROM before it is sealed; no lazy binding, PLT or GOT | §5, §7 |
| P4 | Atoms | The loader makes atoms and `#:symbol_t` for the whole machine; shared objects carry none | §6.3 |
| P6 | Module identity | A module is in the machine once; loading is idempotent by build id | §10.1 |
| P7 | Compatibility | Interface hashes per module, no ELF symbol versioning | §8.2 |
| P9 | Relative relocations | `DT_RELR` | §7 |
| P11 | Names | `.so` for libraries, and the library product's name as `DT_SONAME` | §2, §5 |
| P12 | Debugging | A load map kept by the machine; DWARF tags as positions in blocks named by `DW_AT_linkage_name` | §11 |
| P13 | 32-bit operating system | No `Vm` selects 32-bit shared objects yet. A 32-bit host of the operating system, such as WASM, gets a `Vm` case of its own when it is built, rather than a word size in `Target` | §1 |
