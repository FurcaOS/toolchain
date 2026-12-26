## Context

What exists:

- **Hooks.** `Machine::set_trace_fn` calls back before every instruction, with the address and the stack. `Machine::set_audit_fn` calls back at every abort, while the event and its actor are still intact. With a trace function, native code is off.
- **DWARF.** Debug images hold line tables with the source texts and their MD5, `is_stmt` and `prologue_end`, the declarations, locations of variables, frames, and the sites of generated aborts. Object format §8.8 lists what a debugger does with them. Only LLVM's tools and our tests have read them so far.
- **Loader.** `LoadedFile` gives the base of each file, and tag blocks by symbol. `ufork_elf` checks files, but reads no `.debug_*` sections.

How uFork differs from the machines that debuggers usually serve:

- Several events are handled at once, one instruction of each in turn. None of them is a thread of the host.
- A handler ends at `await`. The reply starts a new event in another actor that the compiler made.
- The effects of a handler count only when it ends. An abort discards them.
- An idle machine has no code to stop in, only actors that wait.

## Goals / Non-Goals

**Goals:** one core for the terminal and for DAP; the same answers in both; nothing changes for `furca-emu`; a program behaves under the debugger as it does without.

**Non-Goals:** those of the proposal.

## Decisions

### D1: A program of its own, in `emu/`, in C++

`furca-debug` links the machine and holds it in the same process. New targets: `ufork_dwarf` (reads debug information, knows no machine), `furca_debugger` (the core, the terminal and DAP), and the program.

*Alternatives:* An option of `furca-emu` would bring a second user interface and a JSON reader into the tool that runs programs. A debugger written in Furca could not look into the machine that it runs on. A GDB server would need GDB or LLDB to know uFork's linked stack and vendor codes.

### D2: Stop inside the callbacks

The trace callback decides whether to stop. If so, it stays in the callback and answers requests until one of them continues the run. Aborts do the same in the audit callback. The interpreter and the scheduler need no change, and no memory is collected while the program is stopped.

The usual case must be fast: one bit for each ROM quad tells whether anything can happen there. Only then does the debugger look further. While a step is active, it compares the event and the depth first.

*Alternative:* `run_loop(1)` in a loop, which loses the moment of the abort and polls devices at other times than a normal run.

### D3: Requests arrive while the program runs

A second thread reads the input and puts complete requests into a queue. The machine's thread alone touches the machine: it looks at the queue every 256 instructions, and at once when stopped. While the machine waits for a timer or for input, a `HostClock` of the debugger waits instead, and a request wakes it.

With `--deterministic`, the clock is virtual. Time spent while stopped does not count there. In real time, timers go on, and the guide says so.

### D4: Threads are events

DAP and the terminal show each event in progress as a thread, named after its actor and handler, such as `Counter.increment`. Ids are never reused in a session. When one stops, all stop (`allThreadsStopped`).

One more thread, `machine`, is always there. Its single frame shows all actors and the queued events. It is the thread that stops when the user pauses an idle machine.

*Alternative:* actors as threads. There can be thousands, and nearly all have no stack.

### D5: Steps follow one event

| Step | Stops at |
|---|---|
| over | the next statement of the same event at the same or a smaller call depth |
| into | the next statement of the same event at any depth |
| out | the next statement after the function has returned; in a handler, as "over" at its end |
| any, at an `await` | the first statement of the continuation of this `await` |
| any, at the end of the event | nowhere: the program goes on until something else stops it |

The call depth comes from unwinding with `.debug_frame`. For `await`, the debugger notes the actors that the event creates. When one of them runs a subprogram with `DW_CC_UFORK_continuation` inside the current one, the step ends there. If the `await` fails without `else`, no statement follows and the step ends like the event.

Breakpoints and aborts stop during a step, also in other events.

### D6: Finding source files

The DWARF names files relative to the folder in which they were compiled, such as `money.furca`. A breakpoint comes with an absolute path. The debugger takes the file entries whose name is the longest matching end of that path, and compares the MD5. If the text differs, the breakpoint is not verified, with the message that the file has changed since the build.

For the other direction, it looks in the folders given with `--source DIR` (`sourcePaths` in DAP), then in that of the program. A file that is not there, or differs, is shown from the text in the image (`sourceReference`).

A line without a statement moves the breakpoint to the next line that has one in the same body.

### D7: Values as Furca shows them

One module formats a word with its Furca type as a string:

- records and enum cases by `DW_AT_UFORK_type_quad`, with field names;
- lists, tuples and dicts by their type; `String` as text; `Char` as a character;
- atoms by their names; actors by the class type of their behavior, such as `Counter`;
- messages by `DW_AT_UFORK_tag`, such as `increment(by: 2)`;
- anything else as `furca-emu` prints it.

A value that does not fit its type is shown raw, never guessed. Lists are cut after 100 elements and can be unfolded further. Every walk has a limit, because broken programs can build cycles.

`print` and `evaluate` take the expressions of D11. They run no code of the program, so looking never changes it. Hidden variables are left out unless `--hidden` is given.

### D8: The protocol

JSON and the DAP framing are written in the project, about 400 lines with tests. The emulator has no dependencies at run time, and the reader must cope with damaged input in any case.

Requests: `initialize`, `launch`, `setBreakpoints`, `setFunctionBreakpoints`, `setExceptionBreakpoints` (filter `aborts`, on by default), `configurationDone`, `threads`, `stackTrace`, `scopes`, `variables`, `source`, `evaluate`, `setVariable`, `setExpression`, `exceptionInfo`, `continue`, `next`, `stepIn`, `stepOut`, `pause`, `loadedSources`, `terminate`, `disconnect`. Others are refused with a message. An `attach` is refused too.

Breakpoints honor `condition`, `hitCondition` and `logMessage`. The scopes are *Locals*, *Message* and *Actor*.

In DAP mode, standard output belongs to the protocol. The program's output goes out as `output` events, and its input comes from the file in `stdin`, or is empty. In the terminal, `--stdin FILE` does the same, since the terminal reads the commands.

`--port` listens on `127.0.0.1` only, for one session, and prints the port. Anyone who can connect controls a program with the rights of the user, so there is no option for other addresses.

### D9: Options of the machine

The debugger takes the options of `furca-emu` that decide how a program runs: `--fs`, `--lib-path`, `--quota`, `--refill`, `--ram-max`, `--rom-max`, `--deterministic`, `--seed`, `--grant-all`. The code that parses them and installs the devices moves from `furca-emu` into a place that both use. `launch` has the same settings by name.

An event that waits in the debugger costs no cycles, so quotas are as in a normal run.

### D10: Visual Studio Code

The extension declares the debugger `furca` and starts `furca-debug --dap`, whose path comes from the setting `furca.debugger.path`. `launch` needs `program`, the ELF file, and may name a `preLaunchTask` that builds it. As for the compiler, nothing starts in an untrusted workspace.

### D11: Expressions, conditions and log points

One small language serves `print`, conditions, log points and new values. The debugger evaluates it itself, on the values of the stopped frame:

- names, followed by `.field`, `.0` or `[index]`;
- the literals of Furca, numbers with a point included;
- lists, tuples, and constructors of records and enum cases, such as `Point(1, 2)`;
- `+ - * / %` and comparisons for fixnums and `Fixed`, `!`, `&&`, `||`, `is` with the name of a type.

`==` compares contents, also of texts and records, where the program itself may compare identity. The guide says so. Function calls are refused, and so are operators on other records, since they call methods of the program. The message points to `eval`.

When a breakpoint is hit, the condition decides first, then the hit count, and then the program stops or the text is logged. Syntax errors are reported when the breakpoint is set. If a condition cannot be evaluated, for example because a variable does not exist yet, the program stops and shows why: a condition that is silently false would hide the mistake. A log point writes the error in place of the value and goes on. `{{` and `}}` write braces.

Log points go to the terminal or out as `output` events, never into the output of the program.

*Alternative:* using D13 for everything. A condition would then take the time of a compilation, and looking could send messages.

### D12: Changing values

`set NAME = VALUE` in the terminal, `setVariable` and `setExpression` in DAP. The left side is a name with fields, positions or indexes, the right side an expression of D11.

Values in uFork are shared: two variables can hold the same list, and constants lie in ROM. So the debugger never overwrites a value. It builds a new one along the path, `Point(x: 5, y: p.y)` for `set p.x = 5`, and puts it where the variable lives. No other variable changes, as in Furca itself.

| Variable | Where the new value goes |
|---|---|
| local variable, argument of a function | a new stack for this event down to the slot, because a closure or list may share the old one |
| part of the message | a new message for this event; other events with the same message keep theirs |
| field of the actor | the state of the actor. In the transaction of the event too, unless a `become` has already set the next state there |
| value that the compiler folded, `const` | refused, with this reason |

The new value must have the declared type of the variable. Capabilities cannot be written as numbers; an actor can only be assigned from a variable that holds one. So the debugger keeps the rule that nobody can guess a capability.

The new quads come from the free memory of the machine and are not charged to a sponsor. At an abort, nothing can be changed, because the event is over. A changed field stays when the transaction aborts later, unlike the assignments of the program: the user, not the event, has changed it.

Copies that the program made earlier, such as captured variables of a closure, keep the old value.

### D13: Evaluating a line of Furca

`eval LINE` in the terminal and the debug console of an IDE (`evaluate` with the context `repl`) run a line as if it stood before the statement at which the frame stopped. `print`, hovers, watches, conditions and log points keep to D11: an editor evaluates those by itself, and nothing may change by looking.

**Compiling.** The debugger takes the text of the module from the image and adds one function to it: inside the actor for a handler, inside the type for a method, else at the top. The variables of the frame are its parameters, copied into `var`s, and it returns the value of the line and the new values of the variables:

```furca
fn debugger_line(count_0: Fixnum, limit_0: Fixnum) -> Any {
    var count = count_0
    var limit = limit_0
    let result: Any = LINE
    (result, count, limit)
}
```

`furca-compile` translates this as a debug build. All rules of the language and the messages of the compiler apply; the debugger moves their positions to the line that the user typed. A trial with the present compiler has shown that such a function may use `send`, and that its variables may have the names of fields.

**Loading.** From the object, the debugger takes only the new function and the lambdas in it. References to everything else go to the symbols of the running program, so that the line works with the same functions, record types, tags and atoms. Debug images keep the symbols of private declarations. What the linker left out of the image, because nobody used it, comes from the object too, or from that of the imported module. The code goes behind the loaded ROM and is removed when no longer needed.

**Running.** The debugger lets the machine execute the function in the stopped event, on a stack of its own, while all other events stand still. Then it writes changed variables back as in D12.

- *Effects.* `send` and `create` belong to the transaction of the event: messages leave when the handler commits, and never if it aborts.
- *Failure.* If the line aborts or an instruction fails, the debugger shows the reason, and restores the stack, the messages to send and the variables. The event goes on as if nothing had been evaluated.
- *Limits.* The line costs the sponsor nothing. It ends after ten million instructions, or when the user pauses.
- *Breakpoints* do not stop within the line.

**Refused**, each with a reason:

- `await`, `become`, `return`, and `break` or `continue` outside a loop of the line. The first two end or replace the handler, and the compiler allows `await` only in handlers.
- Calls of functions of the actor that assign its fields. The fields are variables of the line here, so such a function would not see them. The user can assign the fields directly.
- Lines while no event is stopped. Assignments at an abort.

A name declared with `let` is gone after the line.

**Settings.** `--compiler PATH` and `-I DIR`, as for `furca-compile`; the extension passes on its settings for the compiler. Without a compiler, `eval` and the console understand the expressions of D11 and say how to get the rest.

*Alternatives:* An interpreter for Furca in the debugger would be a second implementation of the language, with errors of its own. Linking the added module as a whole would create a second set of record types, whose values the program does not recognize.

### D14: Tests

- **`ufork_dwarf`:** its reading of whole images equals that of `llvm-dwarfdump` where LLVM is installed. Damaged sections give errors; a fuzz target covers them.
- **Core:** small programs in `emu/tests/debug/`, compiled with `seed/furca`, and scripts of commands with their expected output.
- **DAP:** recorded sessions with expected answers, sent at once and byte by byte.
- **Same behavior:** the examples run under the debugger, without stops, with the output and the number of instructions of `furca-emu`.

## Risks / Trade-offs

- **Frequent conditions.** Each hit evaluates the condition. → It is parsed once. The goal of three times the interpreter's time holds without breakpoints.
- **Wrong stack after a change.** A mistake here breaks the program in ways that look like its own errors. → Tests change every kind of variable at every statement of small programs, run them to the end, and check memory and the value of all others.
- **Time of an evaluation.** Each line starts the compiler for the whole module. → Measured in group 11. A line that D11 understands runs without the compiler.
- **Module text that no longer compiles**, because objects of imported modules are missing or newer. → The compiler's message is shown; D11 still works.
- **Errors in the DWARF.** Nobody has used it this way yet. → Group 6 compares backtraces and variables with values that are known at every statement of the examples. Errors are fixed in the compiler, and the seed must then be renewed.
- **Slower programs.** Each instruction calls the hook. → The goal is at most three times the time of the interpreter without stops, measured in group 17.
- **Steps over `await` in unusual code**, such as an actor that several replies reach. → The step then ends at the first of them. Breakpoints work in any case.
- **Large programs.** The compiler itself has 9 MB. → The debugger reads line tables at the start and the rest of a module when it is needed.
- **Stopped timers.** In real time, waiting for the user makes timeouts expire. → The guide recommends `--deterministic`.

## Open Questions

None that hold up the work.
