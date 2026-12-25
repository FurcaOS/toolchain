## ADDED Requirements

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

## MODIFIED Requirements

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

### Requirement: Observation switches native code off
The machine SHALL execute every instruction with the interpreter while a trace function is set or the decoded-instruction cache is switched off. A trace function SHALL be set before the machine first runs. When the run loop returns at a step limit, the numbers of steps and instructions and the quotas SHALL be exact, and the machine SHALL tell how many instructions its handlers are ahead.

#### Scenario: Traced hot loop
- **WHEN** a loop runs 10000 rounds with `--trace`
- **THEN** the trace has a line for every executed instruction

#### Scenario: Stop while handlers are ahead
- **WHEN** a run of three computing actors stops at a step limit and is then continued to its end
- **THEN** the counters at the stop and the results at the end are those of the interpreter
