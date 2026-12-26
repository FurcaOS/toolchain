## Why

Whoever looks for an error in a Furca program has only `furca-emu --trace`, which prints every machine instruction, and abort reports that name a symbol but no line. Debug builds already describe lines, variables, frames, actors and messages in DWARF (object format §8), made for a debugger that does not exist yet.

## What Changes

- **A new program `furca-debug`** runs a debug build for the target `os` and stops, steps and shows values as the Furca source has them.
- **Use in the terminal:** commands such as `break hello.furca:12`, `next`, `print count` and `actors`, also from a file for scripts.
- **Use from IDEs:** `furca-debug --dap` speaks the Debug Adapter Protocol on standard input and output, `--dap --port N` on a local port.
- **Stopping:** at lines, at functions and handlers by name, at aborted transactions, at the start, and on request. Breakpoints accept conditions and hit counts.
- **Log points:** a line prints a text with values, such as `count is {count}`, and the program goes on.
- **Stepping:** over, into and out of calls. A step over an `await` stops where the reply continues the handler, although the machine handles other events in between.
- **Looking:** backtraces, local variables, the message with the name of its selector, the fields of the actor, records and lists that can be unfolded, all actors, and the events that wait.
- **Changing values:** variables, parts of the message and fields of the actor get new values while the program is stopped.
- **Evaluating a line of Furca:** any expression or statement runs at the place of the stop, with calls of the program's functions, assignments, `send` and `create`. The Furca compiler translates it.
- **Aborts:** a stop shows the reason, the failed expression and its line, before the effects of the transaction are discarded.
- **The extension for Visual Studio Code** starts the debugger for `.furca` programs.

## Non-goals

- Stepping backwards.
- Attaching to a program that already runs, or to an FPGA or a browser.
- Programs for `js`, `rust` and `fpga`.
- Native code: under the debugger, the interpreter runs everything.
- Building the program. The debugger takes a finished ELF file.

## Capabilities

### New Capabilities

- `furca-debugger`: the command line, stopping, log points, stepping, showing and changing values, evaluating lines, and the Debug Adapter Protocol.

### Modified Capabilities

- `vscode-extension`: starting the debugger, breakpoints in `.furca` files, and its settings.

## Impact

- `emu/`: a DWARF reader, the debugger as a library and the program `furca-debug`, in C++ and without new dependencies. `furca-emu` keeps its behavior and speed.
- `editors/vscode/`: the debugger in the manifest, settings, tests.
- `.github/workflows/emulator.yml`: tests that debug real programs, compiled with `seed/`.
- `docs/dev/emulator.md`: the debugger leaves the list of what is out of scope. A guide goes to `emu/`.
- The compiler and the linker stay as they are, unless the debugger finds errors in the DWARF.
