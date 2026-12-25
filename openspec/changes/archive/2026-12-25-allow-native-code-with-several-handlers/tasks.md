Each group is a chunk of at most ten minutes of work, without the time of long test runs. Groups 1 to 9 lead to the gate in group 10; the groups after it depend on its result.

## 1. Benchmarks

- [x] 1.1 Add `emu/tools/bench/actors.furca` (eight actors that each compute a loop) and `emu/tools/bench/fib_actor.furca` (actor Fibonacci)
- [x] 1.2 Let `emu/tools/bench.sh` compile, link and measure both next to the toolchain tasks
- [x] 1.3 Record the numbers before the change with `--jit off` and `--jit on`

## 2. Cheap checks first (D9)

- [x] 2.1 Split `run_native` into a check whether the current instruction has native code and the run itself
- [x] 2.2 Call `work_pending` in `run_loop` only after that check succeeds
- [x] 2.3 Run all emulator tests and measure actor Fibonacci again

## 3. Leads beside the queue (D4)

- [x] 3.1 Add `Lead` and a ring buffer of them to the machine, moved by `cont_enqueue` and `cont_dequeue`, only with a JIT compiler
- [x] 3.2 Add `jit_lead` to `Config`, 64 by default, with 0 for off
- [x] 3.3 Unit tests: the ring stays in step with the queue through enqueue, dequeue, growth and wrap-around

## 4. Costs of a path (D3)

- [x] 4.1 Let the compiler keep, for each path, a table with the memory that each instruction is charged
- [x] 4.2 Store the position of the path's costs in `NativeState` where native code leaves
- [x] 4.3 Enter native code once for each path of a lead; end a lead after 8 paths
- [x] 4.4 Unit tests: for each instruction, the table equals what the interpreter charges

## 5. Reading only what does not change (D6)

- [x] 5.1 Make `quad -n` retreat on a RAM quad whose type is not a constant type
- [x] 5.2 Tests: taking apart a sponsor and its quota in native code gives the interpreter's result
- [x] 5.3 Tests: pairs, dictionaries and the program's own types are still taken apart in native code

## 6. The turn of a lead (D1, D2)

- [x] 6.1 Move the failure path of `execute_instruction` into a function of its own
- [x] 6.2 Add the turn of a lead: signal, cycle, memory, counters, then the tail of the queue; failures take the path of 6.1
- [x] 6.3 Unit tests: a turn that finds the quota used up, the sponsor suspended or the sponsor stopped aborts as the interpreter does

## 7. Entering native code ahead (D1)

- [x] 7.1 Let `run_native` run ahead when other handlers are runnable or events wait, with the lead limit as the budget and without charging
- [x] 7.2 Keep the way of today for a single handler without a lead
- [x] 7.3 Count `native_instructions` at the turns
- [x] 7.4 Tests: two and three computing actors use native code and agree with the interpreter

## 8. RAM used ahead (D7)

- [x] 8.1 Count the quads that leads hold, and let RAM exceed `ram_max` by them
- [x] 8.2 Stop running ahead at an eighth of `ram_max`
- [x] 8.3 Tests: the smallest sufficient `--ram-max` of the interpreter also suffices with leads; the collector keeps everything that a handler ahead still uses

## 9. Stops (D8)

- [x] 9.1 Add the query for the instructions that leads hold, and state in `machine.hpp` that a trace function is set before the first run
- [x] 9.2 Let `support/differential.hpp` skip the stack and instruction pointer of a continuation with a lead, and compare everything at the end
- [x] 9.3 Tests: step limits from 1 to 200 and slices from 1 to 45 with 2, 3 and 9 handlers

## 10. Gate (D10)

- [x] 10.1 Run `bench.sh` with `--jit off`, with `jit_lead` 0 and with leads; record all numbers in the design
- [x] 10.2 Try lead limits of 64, 256 and 1024, 4, 8, 16 and 32 paths; choose
- [x] 10.3 Decide: computing actors at least 3 times as fast as the interpreter and no single-handler task more than 3 % slower than before; otherwise stop and report

## 11. Many turns in one loop (D5)

- [x] 11.1 Take turns in a loop over the leads while no event waits, up to the next limit, poll or check for garbage
- [x] 11.2 Keep the quotas of the current sponsor in local variables; end the loop at a signal or when a quota does not suffice
- [x] 11.3 Cut the queue in RAM once at its new head
- [x] 11.4 Tests: steps, quotas and polls equal those of the interpreter

## 12. Quotas and signals

- [x] 12.1 Tests: two loops under one sponsor with every cycle quota and every memory quota up to 200
- [x] 12.2 Tests: separate sponsors, a controller that refills, and one that stops or reclaims while handlers are ahead
- [x] 12.3 Tests: one handler reads the quota of a sponsor whose other handler is ahead

## 13. Events, timers and errors

- [x] 13.1 Tests: messages sent while others are ahead are dispatched at the same step
- [x] 13.2 Tests: a timer in a deterministic run fires at the same step
- [x] 13.3 Tests: errors behind a lead are audited at the same step, with the same reason
- [x] 13.4 Tests: ROM is written and cleared, as when libraries are loaded and unloaded, while handlers are ahead

## 14. Generated programs

- [x] 14.1 Let the generator make programs with several handlers, shared and separate sponsors, and messages between them
- [x] 14.2 Run the comparison tests on them, also with small `jit_lead` values and small RAM
- [x] 14.3 Fuzz with `jit_fuzz` for at least 30 minutes in parallel jobs; fix what it finds

## 15. Checks on the toolchain

- [x] 15.1 All emulator tests in the presets `dev` and `release`, with the sanitizers, and with everything compiled
- [x] 15.2 Both bootstraps, `compile/bootstrap.sh` with `--optimize-check`, and both test suites with `--jit on`; the images are the same byte for byte. `compile/tests/opt_runs.sh` must leave out the statistics of the JIT compiler when it compares the runs
- [x] 15.3 Run `bench.sh` for the final numbers and check them against the goals of the design and the 5 % of the specification

## 16. Documentation

- [x] 16.1 `docs/dev/emulator.md` §7.6: running ahead, the turn of a lead, many turns in one loop, the new numbers
- [x] 16.2 §8.1: quads used ahead; §13: replace J5 and add the decisions D1, D3 and D7
- [x] 16.3 `openspec validate --all --strict`

## 17. CI

- [x] 17.1 Push the branch, after approval, and see the emulator, linker and compiler workflows pass on Linux with GCC 12 and Clang 16 and on macOS (the clang-tidy job of the emulator workflow fails, as it does on `main`)
