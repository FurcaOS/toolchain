## Context

Each step of `run_loop` executes one instruction of the continuation at the head of the continuation queue, puts it at the tail, and dispatches at most one event. `run_native` returns at once unless one continuation is runnable and the event queue is empty (decision J5 of `add-emulator-jit`), because native code executes many instructions without giving others their turn.

Measured on 2026-12-24 with an instrumented copy of the interpreter, on an Apple M3 Pro. A *stretch* is a run of instructions of one handler between two that only the interpreter executes (`actor`, `sponsor`, `end`, `dict`, `deque`):

| Program | Instructions | Native code could execute | Several handlers runnable | Mean runnable | Stretches |
|---|---|---|---|---|---|
| eight actors, each a loop of 20000 rounds | 2.88 million | 99.99 % | 99.99 % of steps | 7.4 | 360000 instructions each |
| actor Fibonacci of 21 | 1.81 million | 88 % | 99.99 % of steps | 4870 | mostly 8 to 31 instructions |

Both execute 0 native instructions today. In a profile of actor Fibonacci of 27 with `--jit on`, about a quarter of the samples are in the garbage collector and about 7 % in `work_pending` and the `pending` functions of the devices, which the loop calls before `run_native` looks at the queues.

What makes a solution possible: the instructions that native code executes read only the handler's stack, its message, the actor's state, ROM and quads that do not change, and write only the handler's stack and new quads. The only shared things that they touch are the quotas of the sponsor and the free list.

## Goals / Non-Goals

**Goals:**
- Native code for handlers that compute while others are runnable, with the results of the interpreter, step for step.
- Eight computing actors at least 5 times as fast as the interpreter; actor Fibonacci no slower than the interpreter, and faster if short stretches allow it.
- No loss for programs with a single runnable handler: the numbers of `bench.sh` stay within 3 %.

**Non-Goals:**
- Those of the proposal. In particular the order of instructions between handlers stays that of the interpreter in every visible respect; it is not made cheaper by changing it.

## Decisions

### D1: Handlers run ahead, and pay for it at their turns

At its turn, a handler that is not ahead may enter native code. If this executes n instructions, its *lead* becomes n. Each of its turns, the current one included, then uses up one instruction of the lead: the scheduler checks the signal of the sponsor, charges the cycle and the memory of that instruction, counts a step and an instruction, and moves the continuation to the tail. When the lead is 0, the handler executes its next instruction at its turn as always. `dispatch_event` runs after every step, unchanged.

Since only pure instructions run ahead, nobody can see that they are done. Every `actor` and `end` happens at its own turn, so events are sent and dispatched in the same order.

*Alternatives:* changing the scheduler to give each handler a slice of many instructions is simpler and faster, but reorders messages and moves the points where quotas run out, so runs would differ with and without the JIT compiler. Letting the interpreter use the same slices would keep both equal, but departs from uFork's `scheduler.md`.

### D2: No rollback

The one thing that can go wrong after instructions have run ahead is that a turn finds the quota used up, or the sponsor suspended or stopped. The interpreter then aborts the transaction and keeps the event for a retry. That discards the stack and everything that the handler made, so it does not matter how far ahead the handler was. The turn of a lead therefore ends in the same code as a failed instruction, and nothing has to be undone.

An instruction that would fail is never part of a lead: native code retreats before its path, as today.

### D3: The memory quota is charged instruction by instruction

Cycles are one per instruction, but the memory differs, and another handler of the same sponsor may read the quota or run out of it in between. For each path the compiler already knows what each instruction would allocate. It appends this as a row of bytes to a table of the machine.

Ahead of its turns, a handler leaves native code at the end of every path, and the machine enters again for the next one. The code that leaves stores the position of the path's row in `NativeState`; a lead keeps up to 8 of them. Code that stays in native code, which is all that a single handler runs, does nothing for this. The table is emptied with the native code, but not while a lead still needs it.

A lead ends after 8 paths, or after `jit_lead` instructions, 64 by default (D10).

*Alternative:* charging a path's memory at its first turn needs no table, but `E_MEM_LIM` could then come up to 63 instructions early. Charging at the time of the native run is wrong for the same reason.

While a handler runs ahead, native code checks its budget against the lead limit instead of the sponsor's quota. That only decides how far it gets, not what is charged.

### D4: Leads live beside the continuation queue

The continuation quad has no free field, and programs and the collector know its layout. The machine keeps the leads in a ring buffer in host memory with one entry of 64 bytes per runnable continuation, in the order of the queue; `cont_enqueue`, `cont_dequeue` and `cont_rotate` move both. An entry has the continuation, its sponsor, the instructions left and the rows of their costs. It exists only while a JIT compiler is active.

### D5: Many turns in one loop

A turn that only uses up a lead needs nothing from the continuation. While no event waits, the scheduler therefore takes such turns in a loop over the ring alone, with the quotas of the sponsor in local variables, and leaves the queue in RAM as it is. At the end it cuts the queue at its new head and joins the old ends, which takes the same time however many turns passed. The loop ends before a handler that is not ahead, before a sponsor with a signal or too little quota, and at the next step limit, device poll or check for garbage.

*Alternative:* passing only whole rounds, when every handler is far enough ahead, was planned first. With many handlers one of them is nearly always at its end, and the loop is fast without that condition.

A single handler without a lead still runs as before, without the lead limit.

### D6: Native code does not read quads that others may change

A program can take apart a sponsor with `quad -4` and get at its quota, which other handlers change. Quads that never change have a type that is a `#type_t` quad in ROM and none of `#sponsor_t`, `#actor_t`, `#proxy_t`, `#stub_t` and `#free_t`. `quad -n` on another quad in RAM retreats, so the interpreter reads the value at the right turn. The check costs a few instructions in `quad -n` only. `typeq` needs none: the type of such a quad does not change, and a number is never equal to a type.

Two cases remain in which a lead can read an old value. A program may forge a `#sponsor_t` quad with `quad 4` and have `sponsor memory` write into any quad; or it may keep a pointer to an event that it read out of a sponsor, whose quad is reused after the event. Results of the second kind already depend on the allocation of quads. The specification excludes both from equivalence, not from memory safety.

*Alternative:* the interpreter could refuse sponsors that `sponsor new` did not make. That is a change to uFork's semantics and does not belong here.

### D7: RAM that is used ahead does not count toward the maximum

Handlers that are ahead hold quads earlier than in the interpreter. Near `ram_max` a program could thus get `E_NO_MEM` that it would not get otherwise. The machine counts the quads that leads took and have not yet paid for, and lets RAM exceed `ram_max` by that number. The number is limited to an eighth of `ram_max`; at the limit, handlers stop running ahead. A fixed limit of 65536 was tried: with 100000 short handlers it let only 25 % of the instructions run ahead, instead of 88 %. Native code that finds no free quad retreats, as today.

### D8: A stop may find handlers ahead

At a step limit, `run_loop` returns with the leads kept, and the next call goes on with them. Steps, instructions and quotas are exact, but the instruction pointer and stack of a continuation may be ahead. The machine tells how many instructions its leads hold. The comparison of the tests ignores the stack and instruction pointer of a continuation with a lead, and compares everything at the end. A trace function has to be set before the machine first runs; the tool does so.

### D9: Cheap checks first

`run_loop` asks the devices for pending work only once the head of the queue is known to have native code. This is useful without the rest and comes first.

### D10: A gate after the prototype

Entering and leaving native code costs time, and the stretches of small handlers have about 15 instructions. After D1 to D9 worked, the programs were measured. The work was to stop if the computing actors were not at least 3 times as fast as the interpreter, or single handlers lost more than 3 %.

The gate was passed on 2026-12-24 on an Apple M3 Pro, with medians in seconds:

| Program | `--jit off` | `--jit on` before | `--jit on` now | Against the interpreter |
|---|---|---|---|---|
| eight computing actors, 14.4 million instructions | 2.35 | 2.46 | 0.25 | 9.5 × |
| actor Fibonacci of 26, 20 million instructions | 1.14 | 1.31 | 0.70 | 1.6 × |
| compile `text.furca` | 1.18 | 0.203 | 0.197 | 6.0 × |
| compile `token.furca` | 2.14 | 0.216 | 0.209 | 10 × |
| compile `resolve.furca` | 20.0 | 1.45 | 1.43 | 14 × |
| link the linker | 102 | 3.86 | 3.69 | 28 × |

The limits of a lead, with `--jit on`:

| Instructions | Paths | Computing actors | Actor Fibonacci |
|---|---|---|---|
| **64** | **8** | 0.248 | 0.696 |
| 256 | 4 | 0.271 | 0.705 |
| 256 | 8 | 0.350 | 0.690 |
| 256 | 16 | 0.314 | 0.720 |
| 1024 | 8 | 0.349 | 0.709 |
| 1024 | 16 | 0.313 | 0.725 |
| 1024 | 32 | 0.270 | 0.773 |

64 is also the length of the longest path, so every path fits. Short stretches gain too, so a lead needs no minimum length.

## Risks / Trade-offs

- [Accounting that is wrong by one step shows only in rare interleavings] → the tests for every limit and every quota run with 2 to 9 handlers; generated programs and the fuzzer get several handlers, shared and separate sponsors and timers.
- [Work for a handler that is then aborted is lost] → at most `jit_lead` instructions per abort.
- [Leads for very many handlers take host memory] → 64 bytes each, next to at least three quads of 32 bytes.
- [Two ways of scheduling are harder to understand than one] → the turn of a lead is one function next to `execute_instruction` and shares its failure path; §7.6 describes it.

## Migration Plan

Nothing to migrate: programs and options stay, and the JIT compiler is off by default. `jit_lead` 0 switches running ahead off and gives today's behavior, for comparison and as a way back.

## Open Questions

- Whether the exclusion of forged sponsors (D6) should stay, or `quad 4` should rather not make a `#sponsor_t` quad.
