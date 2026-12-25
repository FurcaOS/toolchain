# emulator-jit Specification

## Purpose

Defines the JIT compiler of `furca-emu`: the hosts it supports, that a run with it gives the same results as a run with the interpreter alone, when code is compiled and dropped, and how native code stays within the memory of the machine.

## Requirements

### Requirement: Supported hosts
The JIT compiler SHALL generate AArch64 code on macOS on Apple silicon and on 64-bit Linux, including 64-bit Raspberry Pi OS on the Raspberry Pi 3, 4 and 5. The code SHALL use only instructions of the ARMv8.0-A base architecture. On every other host the emulator SHALL build without the JIT compiler and run programs with the interpreter.

#### Scenario: Raspberry Pi
- **WHEN** the hello image runs with `--jit on` on a Raspberry Pi with 64-bit Raspberry Pi OS
- **THEN** standard error shows `#hello` and the tool exits with status 0

#### Scenario: x86-64 host
- **WHEN** the emulator is built on x86-64 Linux and runs a program with the default options
- **THEN** the build succeeds, and the interpreter runs the program

### Requirement: Equivalence with the interpreter
A run with the JIT compiler SHALL give the same results as a run with the interpreter alone: the output and requests of devices, the order in which events are dispatched, the stop reason, the signals and quotas of sponsors, the audit reports, and the numbers of steps and instructions. Only the running time, the addresses of RAM quads, and the number and time of garbage collections with what follows from them, namely when proxies are dropped, files are unloaded and RAM is exhausted, may differ. A program that does not give `E_NO_MEM` with the interpreter SHALL NOT give it with the JIT compiler. This does not cover a program that makes a quad of type `#sponsor_t` with `quad`, or that reads the quad of an event which it reached through a sponsor.

#### Scenario: Instruction tests both ways
- **WHEN** the unit tests of the instructions run with the JIT compiler compiling every instruction at its first execution, and with the JIT compiler off
- **THEN** every test passes both ways

#### Scenario: Compiler output
- **WHEN** the Furca compiler compiles its own modules in the emulator with `--jit on` and with `--jit off`
- **THEN** the object files are identical byte for byte

#### Scenario: Deterministic run
- **WHEN** a program that uses the timer and the random device runs twice with `--deterministic --seed 7`, once with the JIT compiler and once without
- **THEN** both runs print the same and execute the same number of instructions

#### Scenario: Several handlers with one sponsor
- **WHEN** three actors under one sponsor compute, allocate and send messages at the same time, once with the JIT compiler and once without
- **THEN** both runs dispatch the same events in the same order, and end with the same quotas, steps and instructions

### Requirement: Quotas in native code
Native code SHALL charge one cycle per instruction and the memory of every quad that the interpreter would allocate, even for a quad that native code does not need. A handler that runs ahead SHALL be charged at the turn of each instruction, for that instruction. When a quota would be depleted inside a path of native code, the interpreter SHALL execute that path, or the turn of the instruction SHALL fail as in the interpreter, so that the signal is raised at the same instruction.

#### Scenario: Cycle limit in a hot loop
- **WHEN** a compiled loop runs with `--refill never --quota 100000,100,1000`
- **THEN** the tool prints `E_CPU_LIM`, exits with status 2, and has executed as many instructions as with `--jit off`

#### Scenario: Memory charged for unmaterialized values
- **WHEN** a compiled path pushes a value and drops it again
- **THEN** the sponsor's memory quota decreases by one, as in the interpreter

#### Scenario: Quota shared by handlers that run ahead
- **WHEN** two compiled loops run under one sponsor whose cycles or memory suffice for only a part of them, for each such quota up to 200
- **THEN** the signal is raised at the same step as with `--jit off`, and the same events wait for the sponsor

#### Scenario: Quota read by another handler
- **WHEN** a handler takes apart its sponsor and reads the quota while another handler of that sponsor runs ahead
- **THEN** it reads the same numbers as with `--jit off`

### Requirement: Errors in native code
Native code SHALL NOT report errors itself. A path of native code that reaches an instruction which would fail, or a case which native code does not handle, SHALL return with the state of the continuation, the quotas and the stack as they were at the start of the path, and leave the path to the interpreter.

#### Scenario: Failed assertion in a hot loop
- **WHEN** `assert` fails in a loop that runs as native code
- **THEN** the transaction aborts, and the audit function receives `E_ASSERT` with the same actor, event and reason as in the interpreter

#### Scenario: Jump to a value that is not an instruction
- **WHEN** a compiled `jump` pops a fixnum
- **THEN** the audit function receives `E_NOT_EXE`

### Requirement: Memory safety of native code
Native code SHALL NOT read or write host memory outside the machine's RAM, ROM and its own state, whatever words the machine's RAM holds. It SHALL check the bounds and the type of a stack link and of a free quad before it follows them, and leave the instruction to the interpreter if a check fails.

#### Scenario: Broken stack link
- **WHEN** the link of a stack quad is a fixnum with the tag bit of a RAM pointer, or a pointer beyond the top of RAM, and native code reaches it
- **THEN** no memory outside RAM is accessed, and the run goes on as in the interpreter

#### Scenario: Broken free list
- **WHEN** the free list holds a wrong link or the same quad twice, and native code allocates
- **THEN** no memory outside RAM is accessed, and the run goes on as in the interpreter

### Requirement: Selecting code to compile
The machine SHALL count the executions of entry points in ROM and compile an entry point when its count reaches a configured threshold. It SHALL compile only instructions in ROM, and a unit of native code SHALL hold only instructions of one loaded file. Instructions in RAM SHALL always be interpreted. The configuration SHALL let tests compile at the first execution.

#### Scenario: Cold code
- **WHEN** a program executes each of its instructions once, with the default threshold
- **THEN** no native code is made

#### Scenario: Hot loop
- **WHEN** a loop in ROM runs a million rounds
- **THEN** the machine compiles it, and native code executes most of its instructions

### Requirement: Scheduling with native code
While other continuations are runnable or events wait, native code SHALL execute instructions only as running ahead. The order in which handlers take their turns and in which events are dispatched SHALL be that of the interpreter. Native code SHALL return in time for a step limit to end the run at exactly that step, and for a device with pending work to be polled at the same step as in the interpreter.

#### Scenario: Step limit inside native code
- **WHEN** a compiled endless loop runs with `--max-steps 100001`
- **THEN** the run ends after 100001 steps with exit status 3

#### Scenario: Two runnable continuations
- **WHEN** two actors compute at the same time
- **THEN** their instructions alternate as in the interpreter, and their messages arrive in the same order

#### Scenario: Timer during a computation
- **WHEN** a timer falls due while a compiled loop runs in a deterministic run
- **THEN** its event is dispatched after the same number of instructions as in the interpreter

#### Scenario: Computing actors use native code
- **WHEN** eight actors each run a loop of 20000 rounds at the same time
- **THEN** native code executes more than 90 % of the instructions

#### Scenario: Event during a computation
- **WHEN** an actor sends a message to a third one while another handler runs ahead
- **THEN** the message is dispatched at the same step as in the interpreter

### Requirement: Executable memory
Memory for native code SHALL never be writable and executable at the same time for a thread. The total size of native code SHALL have a configured limit. When it is reached, the machine SHALL drop all native code between instructions and compile anew. When the host refuses executable memory, the machine SHALL run the program with the interpreter, unless the JIT compiler was demanded with `--jit on`.

#### Scenario: Full code memory
- **WHEN** a program needs more native code than the configured limit allows
- **THEN** the machine drops the native code, continues, and gives the same results

#### Scenario: Host refuses executable memory
- **WHEN** the host denies the mapping under `--jit auto`
- **THEN** the program runs with the interpreter and gives the same results

### Requirement: Lifetime of native code
All native code SHALL be dropped when any range of ROM is written, cleared or unloaded. No native code SHALL be on the host's stack while the collector runs or a file is unloaded. Native code of one file SHALL reach code of another file only through the machine's table of native entries.

#### Scenario: Reloaded library
- **WHEN** a library with native code is unloaded, and another file is loaded at the same base
- **THEN** the new file's instructions execute, never the native code of the old file

### Requirement: Observation switches native code off
The machine SHALL execute every instruction with the interpreter while a trace function is set or the decoded-instruction cache is switched off. A trace function SHALL be set before the machine first runs. When the run loop returns at a step limit, the numbers of steps and instructions and the quotas SHALL be exact, and the machine SHALL tell how many instructions its handlers are ahead.

#### Scenario: Traced hot loop
- **WHEN** a loop runs 10000 rounds with `--trace`
- **THEN** the trace has a line for every executed instruction

#### Scenario: Stop while handlers are ahead
- **WHEN** a run of three computing actors stops at a step limit and is then continued to its end
- **THEN** the counters at the stop and the results at the end are those of the interpreter

### Requirement: Running ahead
A handler SHALL run ahead only with instructions whose effects no other handler, device or host can see before the handler commits, and which read nothing that others may change. Each instruction executed ahead SHALL take one turn of the handler, at which its quotas are charged, the signal of its sponsor is checked, and the step and the instruction are counted. An `actor`, `sponsor` or `end` instruction SHALL execute at its own turn. The number of instructions that a handler is ahead SHALL have a configured limit, and the limit 0 SHALL switch running ahead off.

#### Scenario: Sponsor stopped
- **WHEN** a controller stops a sponsor while a handler of that sponsor is ahead
- **THEN** the handler's transaction is aborted at the same step as in the interpreter, and none of its messages is sent

#### Scenario: Error ahead
- **WHEN** a handler would fail an `assert` 100 instructions ahead of its turn, while another handler runs
- **THEN** the audit function receives `E_ASSERT` at the same step as in the interpreter

#### Scenario: Limit 0
- **WHEN** the limit is 0 and two actors compute at the same time
- **THEN** no native code runs while both are runnable, and the results are the same

### Requirement: Cost when native code cannot run
The run loop SHALL ask the devices for pending work on behalf of native code only when the current instruction has native code. A program SHALL NOT take more than 5 % longer with `--jit on` than with `--jit off` on the benchmark programs of `emu/tools/bench.sh`.

#### Scenario: Actor Fibonacci
- **WHEN** `emu/tools/bench.sh` runs the actor Fibonacci program with `--jit on` and with `--jit off`
- **THEN** the median time with `--jit on` is at most 1.05 times that with `--jit off`
