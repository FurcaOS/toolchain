# emulator-cli Specification

## Purpose

The `furca-emu` command-line tool: its commands, options, abort reports and exit statuses, as emulator design §10 describes.

## Requirements

### Requirement: Commands
The `furca-emu` tool SHALL provide `run FILE`, which boots a static image, or for a dynamic program enters operating-system mode and loads and starts it with its libraries; `os FILE...`, which loads and starts several dynamic programs in the order given; and `info FILE`, which prints the ELF header, the segments, the notes, and for dynamic files the dynamic section, the modules, the needed modules and the dynamic symbols, without running anything.

#### Scenario: Run a static image
- **WHEN** the user runs `furca-emu run hello.elf` on the 64-bit image of base §10.4 with the debug device in its devices note
- **THEN** standard error shows `#hello` and the tool exits with status 0

#### Scenario: Run a dynamic program
- **WHEN** the user runs `furca-emu run hello.so` on the program of addendum §12
- **THEN** the tool loads it in operating-system mode, standard error shows `#hello`, and the tool exits with status 0

#### Scenario: Static image in os
- **WHEN** the user passes a static image to `furca-emu os`
- **THEN** the tool reports a load error and exits with status 1

#### Scenario: Info
- **WHEN** the user runs `furca-emu info hello.so`
- **THEN** standard output lists the header, the two `PT_LOAD` segments, the notes, the dynamic entries, the module `examples.hello` and the symbols `#hello` and `#pattern`

### Requirement: Options
The tool SHALL accept `--lib-path DIR` (repeatable), `--fs DIR` (repeatable, the directories that the file-system device may use; without it the device is not installed), `--rom-max N`, `--ram-max N` and `--ram-init N` in quads with the defaults 2^20, 2^22 and 2^16, `--quota MEMORY,EVENTS,CYCLES` with the defaults 2^20, 2^16 and 2^24, `--refill always|never` with the default `always`, `--max-steps N`, `--deterministic`, `--seed N` with the default 0, `--grant-all`, `--trace`, `--stats`, `--fail-on-abort` and `--jit auto|on|off` with the default `off`. `auto` SHALL use the JIT compiler where the host supports it and the interpreter otherwise, `on` SHALL demand it, and `off` SHALL use the interpreter alone. An unknown option or a malformed value SHALL print the usage on standard error and exit with status 64. `--jit on` SHALL do the same on a host without a JIT compiler or executable memory, and together with `--trace`.

#### Scenario: Bad number
- **WHEN** the user passes `--ram-max lots`
- **THEN** the tool names the option and the value, prints the usage, and exits with status 64

#### Scenario: Init above maximum
- **WHEN** `--ram-init` is larger than `--ram-max`
- **THEN** the tool reports both values and exits with status 64

#### Scenario: Missing fs directory
- **WHEN** the user passes `--fs` with a directory that does not exist
- **THEN** the tool names the directory and exits with status 64

#### Scenario: JIT demanded on an unsupported host
- **WHEN** the user passes `--jit on` on an x86-64 host
- **THEN** the tool says that this host has no JIT compiler, prints the usage, and exits with status 64

#### Scenario: JIT and trace
- **WHEN** the user passes `--trace` without `--jit`
- **THEN** the interpreter runs the program, and the trace is complete

### Requirement: Abort reports
For each aborted transaction, the tool SHALL print one line on standard error: `abort:` followed by the reason. When the reason is a pair of an atom and a ROM pointer, the generated-abort form of base §8.7, the line SHALL give the kind by atom name and the site with its address, the loaded file and offset in it, and the nearest preceding symbol and offset, taken from `.symtab` if the file has one and from `.dynsym` otherwise; without a symbol, it SHALL give the address alone.

#### Scenario: Report with a symbol
- **WHEN** the debug build of `examples.hello` aborts with `#pattern` at the site q6 after being loaded at `^1000`
- **THEN** standard error shows `abort: #pattern at ^1006 (examples.hello + 0x0c0, in examples.hello::boot + 0x0c0)`

#### Scenario: Stripped file
- **WHEN** the same abort happens in a file with no symbol covering the site
- **THEN** the report gives the site as `^1006 (examples.hello + 0x0c0)`

### Requirement: Trace
With `--trace`, the tool SHALL print, before each executed instruction, its ROM address, its disassembly and the top of the stack, on standard error.

#### Scenario: Traced push
- **WHEN** a traced program executes `push +1` at `^0011` on an empty stack
- **THEN** a line shows `^0011`, `push +1` and an empty stack

### Requirement: Exit status
The tool SHALL exit with 0 when the machine became idle, 1 for a load error, 2 for an error signal of the root sponsor, which it prints with its name from `lib.rs`, 3 when `--max-steps` was reached, 4 when a transaction aborted under `--fail-on-abort`, and 64 for a usage error.

#### Scenario: Quota exhausted
- **WHEN** a looping program runs with `--refill never --quota 1000,100,1000`
- **THEN** the tool prints `E_CPU_LIM` and exits with status 2

#### Scenario: Step limit
- **WHEN** a looping program runs with `--max-steps 100`
- **THEN** the tool exits with status 3

#### Scenario: Abort is fatal on request
- **WHEN** the hello image without a debug capability runs with `--fail-on-abort`
- **THEN** the tool prints the abort report and exits with status 4

### Requirement: Statistics
With `--stats`, the tool SHALL print one line on standard error after the run: `furca-emu: ` followed by the steps of the run loop, the instructions executed and the garbage collections, as `N steps, M instructions, K garbage collections`. When the JIT compiler was active, a second line SHALL follow: `furca-emu: ` and `P native instructions, U units compiled, B bytes of native code`, where P is the part of M that native code executed.

#### Scenario: Counting a run
- **WHEN** the hello image is run with `--stats`
- **THEN** standard error shows `#hello` and then a line with the steps, the instructions and the collections of the run

#### Scenario: Counting with the JIT compiler
- **WHEN** a hot loop runs with `--stats --jit on`
- **THEN** the second line shows more than 0 native instructions, and the first line shows the same steps and instructions as with `--jit off`

#### Scenario: Counting without the JIT compiler
- **WHEN** a program runs with `--stats --jit off`
- **THEN** standard error has only the first line
