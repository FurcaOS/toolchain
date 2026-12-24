# The Furca linker

The linker turns the objects that the Furca compiler writes into files that uFork runs:

- static images for one machine ([object format](../docs/dev/object-format.md) §6, §7);
- dynamic programs and shared libraries for the operating system ([addendum A](../docs/dev/object-format-dynamic.md) §9).

It keeps only the sections that the root reaches, so code that nothing calls is left out.

In a debug build it also joins the DWARF of the objects ([object format](../docs/dev/object-format.md) §8) and relocates it. The addresses of code that was left out become all ones, which debuggers skip.

The linker is written in Furca, so it is itself a uFork program. It runs in `furca-emu`, reads its request on standard input, and reads and writes files through the file-system device. An earlier image of it and of the compiler, stage 0, is kept in [`seed/`](../seed/README.md); it builds the linker and its tests.

## Building

You need the release build of `furca-emu` (`emu/`, `cmake --preset release && cmake --build --preset release`). The dev build of the emulator also works, but it runs the linker about 70 times slower.

```sh
link/bootstrap.sh            # debug build; --release for a release build
```

`bootstrap.sh` builds the linker in three steps:

1. Stage 0 compiles the modules in `furca/link/` into `build/bootstrap`.
2. Stage 0 links them into stage 1.
3. Stage 1, running in `furca-emu`, links the same objects again into stage 2.

The two images must be identical, byte for byte. When a change to the linker alters the images it writes, stage 1, which the older stage 0 wrote, differs; then stage 2 links stage 3, and those two must be identical. The last stage becomes `build/furca-link.elf`, the image that `furca-link` runs by default. When the last two differ, the script prints the first offset that differs and the section it falls in. A debug bootstrap takes about four minutes.

## Running

```sh
link/furca-link [--linker IMAGE] [--fs DIR] [--quota MEM,EVENTS,CYCLES] REQUEST
```

`REQUEST` is a file, or `-` for standard input. Paths in the request are relative to `DIR`, by default the current directory.

The exit status tells what happened:

| Status | Meaning |
|---|---|
| 0 | The linker wrote its outputs. |
| 4 | The linker reported errors, each on a line starting with `furca-link: `, and wrote nothing. |
| 64 | The command line is wrong. |

`FURCA_EMU` names the emulator. `FURCA_LINK_OPTIONS` adds `furca-emu` options, for example `--stats`.

`furca-link` passes `--ram-max 16777216` to `furca-emu`. With the default limit, the emulator collects garbage every 256 instructions once the heap nears it, and a self-link then takes hours instead of minutes.

## The request

A request is UTF-8 text with one directive per line; `#` starts a comment.

| Directive | Meaning |
|---|---|
| `output PATH` | the file to write |
| `kind image\|program\|library` | a static image, a dynamic program or a shared library |
| `target js\|rust\|fpga\|os` | the machine: 32-bit words for `js` and `rust`, 16-bit for `fpga`, 64-bit for `os` |
| `profile debug\|release` | debug by default; a debug build also gets `.symtab`, and the DWARF of the objects that have it |
| `root MODULE` | the module whose `boot` is the root of an image or program |
| `module MODULE` | repeatable: the modules that a library exports |
| `search DIR` | repeatable: where to look for the object `a/b/c.o` of the module `a.b.c`, and for `https/ufork.org/lib/list.asm.o` of the module `https://ufork.org/lib/list.asm` |
| `library PATH` | repeatable: a shared object to link a program or library against |
| `devices KEY...` | the device keys of the note `NT_FURCA_DEVICES` |
| `rom QUADS` | the ROM capacity of the target, checked for images |
| `map PATH` | where to write the map |
| `end` | the end of the request; `furca-link` appends it when it is missing |

The linker reads up to the line `end` because the I/O device does not answer a read at the end of its input.

Shared objects need 32-bit or 64-bit words, so `kind program` and `kind library` require the target `rust` or `os`. A library's `DT_SONAME` is the name of its output file without `.so`.

The request for a library and a program that uses it:

```text
output shared/examples.cell.so
kind library
target os
module examples.cell
search .
```

```text
output shared/cell_user.elf
kind program
target os
root examples.cell_user
search .
library shared/examples.cell.so
devices 0
```

Run the program with `furca-emu run shared/cell_user.elf --lib-path shared`.

Modules that are imported by their URL are in uFork's assembly language; `compile/furca-assemble` writes their objects. When there is no object for such a module, that is an error only if the program reaches something that needs it.

## The map

The map is text with three headings, in layout order. Addresses and sizes are decimal numbers of quads.

```text
kept sections: address, quads, module and section, referrer
  17 12 examples.hello .text.boot root
  29 1 examples.hello .rodata.boot from examples.hello .text.boot
  30 6 examples.hello .rodata.#hello from examples.hello .text.boot
dropped sections: quads, module and section
tag blocks: base, size, name
```

- **Kept sections**: each line names the kept section that first referred to the section, or `root`.
- **Dropped sections**: each line lists a section that nothing kept refers to. A COMDAT copy that lost to another copy is marked `(a discarded copy)`.
- **Tag blocks**: a block fixed by `at` is marked `fixed`. In a shared object the loader places the other blocks, so their base is 0.

## Tests

```sh
link/run-tests.sh [--slow] [NAME...]
```

`tests/tests.txt` lists the steps, and the comment at the top of `run-tests.sh` explains them. The tests check six things:

- **Library tests** (`tests/lib/*_test.furca`): Furca programs that print what a module computes, compared with `.expected` files.
- **Images**: the Furca linker must write the same bytes as stage 0 for the example programs, and the images in `tests/fixtures/images`.
- **Shared objects**: they must match the golden program of addendum §12, for 64-bit and 32-bit words.
- **Running shared objects**: programs and libraries are run in the operating-system mode of `furca-emu`.
- **Modules imported by their URL**: a program that calls uFork assembly, from the objects in `tests/fixtures/url`.
- **Refusals**: requests that the linker must refuse, such as a stale interface, a module in two libraries, or a shared object for `fpga`.

The linker's DWARF is tested with the compiler that writes it, in `compile/tests/dwarf_link.sh`.

The objects in `tests/fixtures` are kept as they are; the README there says where they come from.

After a change that is meant to alter the images, the comparison with stage 0 fails until the seed is updated ([`seed/README.md`](../seed/README.md)).

## Sources

| Path | Content |
|---|---|
| `furca/link/` | the modules `furca.link.*`, listed in the design of the OpenSpec change `add-furca-linker` |
| `ufork/dev.furca` | the device keys of uFork's `dev.asm`, as absolute symbols |
| `furca-link`, `bootstrap.sh`, `run-tests.sh` | the scripts |
| `tests/` | test programs, requests, fixtures and expected outputs |
