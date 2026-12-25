## Why

Native code runs only while a single handler is runnable and no event waits. Programs whose actors work at the same time therefore gain nothing from the JIT compiler, and pay for it: eight actors that each compute a loop execute 0 native instructions, and the actor version of Fibonacci runs at 0.87 times the interpreter's speed. Yet 99.9 % and 88 % of the instructions of these two programs are ones that native code can execute.

## What Changes

- A handler may **run ahead**: at its turn, native code executes a stretch of its instructions at once, although other handlers are runnable or events wait. The scheduler then lets it take its next turns without doing work, one per instruction executed ahead, so that everything visible happens at the same step as before.
- Cycles, memory quota, signals and the counters of steps and instructions are accounted at those turns, not when native code runs.
- Instructions with effects outside the handler (`actor`, `sponsor`, `end`) stay with the interpreter and happen at their own turn, as do `dict` and `deque`.
- While no event waits, the scheduler takes the turns of handlers that are ahead in one fast loop.
- The scheduler does its costly checks, above all asking every device for pending work, only when native code could run.
- `emu/tools/bench.sh` gains two actor programs.
- The specification names the programs whose results may depend on the JIT compiler: those that forge a `#sponsor_t` quad, or read the machine's own event quads through a sponsor.

No option is added, and `--jit off` stays the default.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `emulator-jit`: scheduling, quotas, equivalence and observation cover handlers that run ahead; new requirements for running ahead and for the cost when native code cannot run.
- `ufork-garbage-collection`: quads that a handler allocates ahead of its turn do not count toward the maximum of RAM.

## Non-goals

- Native code for `actor`, `sponsor`, `end`, `dict` and `deque`.
- Running handlers on several processor cores.
- A faster garbage collector, though it takes about a quarter of the time of the actor Fibonacci program.
- Changing the default of `--jit`, which `verify-emulator-platforms` decides.
- Any change to the order of events, to quotas or to the scheduler of the interpreter.

## Impact

- `emu/src/core/`: `scheduler.cpp`, `native.cpp`, `queues.cpp`, `machine.hpp`, `native.hpp`; `emu/src/jit/compiler.cpp`.
- `emu/tests/jit/`, `emu/tests/support/differential.hpp`, `emu/fuzz/jit_fuzz.cpp`, `emu/tools/bench.sh`.
- `docs/dev/emulator.md` §7.6, §8.1 and §13 (J5).
- No new dependencies. Programs, images and the command line do not change.
