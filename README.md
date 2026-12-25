# Furca

Furca is the programming language for the [uFork](https://ufork.org) virtual machine. It is an object-oriented and functional programming language that supports actors and events. It also provides a package manager that acts also as a build tool. The compiler translates the input to the uFork AST and then generates binary machine code for the VM. The binary files are linked such that an executable binary for the VM. It is also possible to implement an operating system that is executed in the VM.

## Contents

| Path | Content |
|---|---|
| [`compile/`](compile/README.md) | the compiler, and an assembler for uFork's assembly language |
| [`link/`](link/README.md) | the linker |
| [`std/`](std/README.md) | the standard library, with uFork's assembly library |
| `emu/` | `furca-emu`, the emulator that runs all of these ([design](docs/dev/emulator.md)) |
| [`docc/`](docc/README.md) | `furca-docc`, which writes documentation comments as HTML pages |
| [`seed/`](seed/README.md) | the images of the compiler and the linker that build the next ones |
| [`editors/vscode/`](editors/vscode/README.md) | an extension for Visual Studio Code |
| `docs/dev/` | the [grammar](docs/dev/grammar.md) and the [object format](docs/dev/object-format.md) |

[`std/README.md`](std/README.md) shows how to compile, link and run a program.
