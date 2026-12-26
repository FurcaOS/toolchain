Each group is a chunk of at most ten minutes of work, without the time of builds and test runs. The exceptions are groups 6 and 17, whose size depends on what they find. The work happens on a branch of its own from `main`.

## 1. DWARF reader: units and lines (D1)

- [ ] 1.1 Read the `.debug_*` sections in `ufork_elf`; the target `ufork_dwarf` with a reader that checks every bound
- [ ] 1.2 Line tables: files with MD5 and text, rows with extent, `is_stmt` and `prologue_end`
- [ ] 1.3 Tests with an image that `seed/furca` compiles, and with cut-off sections

## 2. DWARF reader: declarations (D1, D7)

- [ ] 2.1 Abbreviations and entries: subprograms, types, members, tags, faults, constants
- [ ] 2.2 Range lists and location lists; load the entries of a unit when needed
- [ ] 2.3 Compare with `llvm-dwarfdump` where it is installed

## 3. DWARF reader: frames and locations (D5)

- [ ] 3.1 `.debug_frame`: depth and slot of the return address at an address
- [ ] 3.2 The location expressions of object format §8.5, with a limit and errors for all others
- [ ] 3.3 A fuzz target for the reader

## 4. Running the machine (D2, D3, D9)

- [ ] 4.1 Move options and devices of `furca-emu` to a place that both programs use; its tests still pass
- [ ] 4.2 The session: load, stop inside the callbacks, go on; one bit for each quad
- [ ] 4.3 The queue of requests and the clock that a request wakes

## 5. Values (D7)

- [ ] 5.1 Numbers, texts, characters, atoms, lists, tuples and dicts, with limits
- [ ] 5.2 Records, enum cases, actors and messages by name
- [ ] 5.3 Paths: names, fields, positions, indexes

## 6. Backtraces and variables (D4, D5)

- [ ] 6.1 Events as threads, unwinding, continuations with their handler
- [ ] 6.2 Variables of a frame, message and fields of the actor
- [ ] 6.3 Compare with known values at every statement of the examples; fix what is wrong in the DWARF

## 7. Breakpoints and aborts (D6)

- [ ] 7.1 Find files by path and MD5, lines and names; hit counts; files loaded later
- [ ] 7.2 Stop at aborts, with the failed expression and its line
- [ ] 7.3 Tests: comment line, changed file, handler by name, own reason

## 8. Steps (D5)

- [ ] 8.1 Over, into and out, within one event; recursion and two events at once
- [ ] 8.2 Over an `await`, with and without `else`
- [ ] 8.3 End of an event; a breakpoint during a step

## 9. Expressions, conditions and log points (D11)

- [ ] 9.1 Parser and evaluation: literals, constructors, arithmetic, comparisons, logic; refusals with a reason
- [ ] 9.2 Conditions with hit counts; errors when set and when hit
- [ ] 9.3 Log points with expressions in braces

## 10. Changing values (D12)

- [ ] 10.1 New values along a path, with a check of the type, without overwriting shared ones
- [ ] 10.2 Local variables and arguments: a new stack down to the slot; the message of one event
- [ ] 10.3 Fields of the actor, with and without a `become` before; refusals leave everything as it was
- [ ] 10.4 Change every kind of variable at every statement of small programs, then compare output, memory and all other variables

## 11. Evaluating a line: compiling and loading (D13)

- [ ] 11.1 Add the function to the text of the module, in an actor, a type or at the top; start the compiler; move the positions of its messages
- [ ] 11.2 Read the object: take the new function, apply relocations against the symbols of the program, fetch what the image lacks
- [ ] 11.3 Put the code behind the ROM and remove it; tests with private functions, records and tags; measure the time

## 12. Evaluating a line: running (D13)

- [ ] 12.1 Run in the stopped event with a limit, without cost for the sponsor; write changed variables back
- [ ] 12.2 After a failure, restore stack, messages and variables
- [ ] 12.3 Tests: calls, assignments, `send`, `create`, abort, endless loop, each refusal, no compiler

## 13. Terminal

- [ ] 13.1 Commands with short forms and `help`, `set`, `eval` and `log` among them; the source line at every stop; Ctrl-C pauses
- [ ] 13.2 `--commands` and `--stdin`; the test scripts with expected output
- [ ] 13.3 `actors`, `events`, `threads`, and files without debug information

## 14. DAP: messages (D8)

- [ ] 14.1 JSON reader and writer with limits, and the framing; tests with damaged input
- [ ] 14.2 `initialize`, `launch`, `configurationDone`, `disconnect`, `terminate`, and refusals
- [ ] 14.3 A fuzz target for the reader

## 15. DAP: requests (D8)

- [ ] 15.1 Breakpoints with conditions and log messages, steps, `pause` and the events
- [ ] 15.2 `threads`, `stackTrace`, `scopes`, `variables`, `source`, `evaluate`, `setVariable`, `setExpression`, `exceptionInfo`
- [ ] 15.3 `--port` on the local host; recorded sessions as tests

## 16. Visual Studio Code (D10)

- [ ] 16.1 Debugger, breakpoints, settings and example configuration in the manifest
- [ ] 16.2 Start `furca-debug`, with messages for a missing path and an untrusted workspace; tests
- [ ] 16.3 Try a session in the editor by hand

## 17. Behavior and speed (D2, D14)

- [ ] 17.1 The examples give the output and number of instructions of `furca-emu`
- [ ] 17.2 Measure: at most three times the time of the interpreter; `furca-emu` as fast as before

## 18. Documentation

- [ ] 18.1 `emu/DEBUGGER.md`: a first session, commands, launch settings, timers, one other editor
- [ ] 18.2 `docs/dev/emulator.md` (§1, §3.2, §10), the README files, and the extension's README

## 19. Finish

- [ ] 19.1 The emulator workflow runs the debugger's tests with `seed/`; its list of paths names what they use
- [ ] 19.2 Tests with the sanitizers, `clang-tidy`, `clang-format`; `openspec validate add-debugger --strict`
- [ ] 19.3 After a push, the workflows pass on Linux
