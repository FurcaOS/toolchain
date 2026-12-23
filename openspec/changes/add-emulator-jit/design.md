## Context

`furca-emu` executes uFork instructions with an interpreter: one function with a `switch`, called once per step of the run loop. Emulator design §7.5 prepared for a JIT compiler: each entry of the decoded-instruction cache has room for a pointer to native code, ROM never changes once loaded, and unloading a file drops its cache entries. The §7.5 struct with the machine state does not exist yet; the state is in the reserved RAM.

Measurements on an Apple M3 Pro, release build, with the Furca compiler compiling modules of the toolchain:

| Measurement | Result |
|---|---|
| Speed | 25 to 26 million instructions per second, 38 to 40 ns each |
| Instruction mix of the first 3 million | `pick` 19.5 %, `roll` 18.6 %, `drop` 16.8 %, `push` 10.5 %, `if` 8.0 %, `nth` 4.2 %, `quad` 3.8 %, `typeq` 3.5 %, `dup` 3.4 %, `pair` 2.4 %, all `cmp` and `alu` about 6 % |
| Concentration | 90 % of those instructions in 838 ROM quads |
| Continuations | all of 227 million instructions ran with one continuation and an empty event queue |
| Stretches | 91 to 94 % of instructions lie in stretches of more than 8192 without `actor`, `sponsor`, `end`, `dict` or `deque` |

The instruction mix comes from the start of one compile, `link/furca/link/text.furca`; the last two rows from complete compiles of three modules.

Two conclusions shape the design. About 70 % of all instructions only move values on the stack, a linked list of quads in RAM, so the main gain is not to touch that list. And the scheduler hardly matters in these programs, so native code may run long stretches without it.

Constraints: C++23 within GCC 12 and Clang 16 (P8), no run-time dependency (P9), and the interpreter's semantics to the last quota.

## Goals / Non-Goals

**Goals:**

- Run the Furca compiler and linker at least twice as fast on Apple silicon and on a Raspberry Pi. This is the condition for `--jit auto` as the default; the measurements suggest more, but only the finished code can show it.
- Results that cannot be told apart from the interpreter's.
- A small JIT compiler that one person can read: one pass, no intermediate representation.
- Room for a second backend.

**Non-Goals:** those of the proposal.

## Decisions

### J1: Own AArch64 encoder, no library

A header `a64.hpp` with one `constexpr` function per instruction form (about 40), and labels with fix-ups. The words it makes are checked in unit tests against words from the LLVM assembler.

*Alternatives:* LLVM is far larger than the emulator and slow to compile with. AsmJit, sljit and similar are smaller but break P9, and their register allocators do not match the need here. Generating C++ and loading it needs a compiler on the Raspberry Pi.

### J2: Baseline compiler with a stack model

The compiler goes once over the quads of a unit and keeps a model of the top of the uFork stack: each entry is a constant, a register, or still in RAM at a known depth. `pick`, `roll`, `drop`, `push` and `dup` then mostly change only the model and make no code. `alu`, `cmp`, `typeq`, `eq`, `if`, `nth`, `msg` and `state` work on registers. `pair`, `part` and `quad` allocate only what a program can reach.

At the end of every path (J3) the model is written back to the stack quads, so each unit starts from the same form: the stack in RAM. Quads whose values are gone are reused and relinked, so most paths allocate nothing.

This is allowed because no instruction gives a program access to a stack quad itself: values are copied out of them. Only addresses, which programs cannot observe, change.

*Alternatives:* One machine-code template per instruction is simpler, but keeps the list in RAM and with it most of the cost. An optimizing compiler with registers across blocks would gain more in loops; it can follow once this one is trusted.

### J3: Units follow control flow from an entry point

An entry point is a quad reached by `jump`, an `if`, the start of a behavior, the return from an instruction left to the interpreter, or a `next` that goes back. The run loop counts entries in the cache entry; at the threshold the compiler makes a unit: the tree of paths from there through `next`, both branches of `if`, and jumps to addresses that the path itself pushed. A path has at most 64 instructions, a unit starts no more after 64, and all come from one loaded file. (First planned as a graph of blocks that each write the stack back. A tree repeats some code, but keeps the model through branches, where most of the gain is.)

At the end of a path, native code looks the next quad up in the cache table and continues there if it has native code, otherwise it returns to the run loop. Links between units always go through this table, so dropping a unit means clearing its entry.

*Alternatives:* Tracing follows the hot path only and handles branches badly that go both ways, which is common in a lexer or parser. Compiling whole functions at load needs symbols that stripped files lack, and compiles cold code. Patching direct links into finished code saves a table lookup, but needs write access to code memory and bookkeeping for unloading.

### J4: The interpreter handles everything rare

Native code never fails halfway. A path has no effect that can be observed before its end. There it checks that the remaining cycles, memory quota and step budget suffice for the whole path, charges them, and writes the stack back. If they do not, or if an operand on the way is a case that native code does not handle, it retreats: it returns with the state of the unit's entry, and the interpreter executes the path, with its error if there is one. Quads that it allocated until then are garbage.

So errors, audits and signals have a single implementation, and no code is needed to leave in the middle of a path. The checks once per path also replace those per instruction; `count_cpu_cycles` and `alloc` account for about a quarter of the profile's samples.

Native code reports which instruction made it retreat. One that does so too often is not compiled again, and the units that hold it are compiled anew without it.

`actor`, `sponsor`, `end`, `dict` and `deque` always end native code. `dict` and `deque` can become calls into the machine later if profiles ask for it.

### J5: Native code runs only when the scheduler has no choice

The run loop enters native code when the first continuation is also the last and the event queue is empty. During the stretch neither can change, because only `end`, `sponsor` and devices add events. Skipping the scheduler's turns is then unobservable. With more continuations, the interpreter alternates between them as before.

The step budget of a stretch is the distance to the step limit and, if a device has pending work, to the next poll. Both are exact; the interpreter executes the rest when a path does not fit. Otherwise native code leaves at the first end of a path after 256 instructions, the run loop checks for garbage, and enters again.

*Alternative:* one native instruction per turn. That keeps any schedule, but gives up the stack model, and thus the gain.

### J6: State block and registers

`ufork_core` gets a struct `NativeState` with a fixed layout: the base and size of ROM, RAM and the cache table, the step budget, the cycles and memory to charge, and pointers to the few helper functions, such as growing RAM. Its address and the RAM base stay in callee-saved registers. Both are read again after each helper call, because RAM can move when it grows; the test option `move_ram_on_alloc` checks this.

Generated functions follow the platform's C calling convention, never use `x18`, which macOS and other systems reserve, and keep the stack aligned to 16 bytes. That is the whole difference between macOS and Linux in the generated code: none.

### J7: Library boundaries

`ufork_core` defines an interface `NativeCompiler` (compile at a quad, run, forget everything) and knows no backend. A new library `ufork_jit` implements it for AArch64 and depends only on `ufork_core`. The command-line tool connects them. CMake builds the backend when the target processor is AArch64; elsewhere `ufork_jit` reports that it is not supported.

| Part of `ufork_jit` | Task |
|---|---|
| `a64.hpp` | encoding, labels |
| `code_memory.cpp` | executable memory, per operating system |
| `stack_model.hpp` | the stack model and the plan to write it back |
| `compiler.cpp` | following the paths, code generation |

### J8: Executable memory

One region is reserved at the start, 16 MiB by default, and filled from the bottom.

- **Linux**, including Raspberry Pi OS: `mmap` readable and writable, `mprotect` to executable after writing. Only whole pages change, and no native code runs while one is written.
- **macOS**: `mmap` with `MAP_JIT`, and `pthread_jit_write_protect_np` around each write. A binary signed with the hardened runtime needs the entitlement `com.apple.security.cs.allow-jit`; a locally built one does not.
- Both: `__builtin___clear_cache` after writing. Instruction and data caches are separate on ARM, so without it a Raspberry Pi may execute stale memory.

The page size is asked at run time: 16 KiB on macOS and on the Raspberry Pi 5's default kernel, 4 KiB elsewhere.

When the region is full, all native code is dropped. Keeping the most used units would need moving or free lists, which only pays off if this ever happens in practice. The same happens when ROM changes: loading and unloading are rare, and a unit may rest on constants of another file, such as a type.

### J9: Tests

1. The instruction tests run a third time, with threshold 1 and the JIT compiler on, as `core_tests_without_decoded_cache` does for the cache.
2. A differential test runs programs in two machines and compares everything that the specification lists. A fuzz target does the same with generated ROM, built on `run_fuzz`.
3. The loader, device and command-line tests run with threshold 1.
4. The compiler and linker bootstraps and test suites run with the JIT compiler; their results must stay identical byte for byte.

AddressSanitizer does not see into generated code. So native code checks every word before it follows it, stack links and the free list included: a program can make a quad of the type `#sponsor_t` with a quota of its choice, and through the `sponsor` instruction change quads that it does not own. A bad link makes the path retreat, and the interpreter gives the result. Tests plant such links. A checked mode for tests aborts on an operand that cannot be encoded.

### J10: Off until proven

The option has the default `off`. A task of `verify-emulator-platforms` switches it to `auto`, when the tests of J9 pass on all three hosts and the goal of twice the speed is met on Apple silicon and on a Raspberry Pi.

## Risks / Trade-offs

- [A wrong translation gives wrong results silently, and the toolchain builds itself with it] → Differential tests and fuzzing (J9), byte-identical bootstraps, and `--jit off` as a fallback at any time.
- [Writing the stack back at the end of every path eats the gain in short loops] → It did not: 6 to 28 times the speed of the interpreter on Apple silicon. If a Raspberry Pi needs more, pass the top entries in registers from the end of a path to the start of its own unit.
- [The Raspberry Pi gains less than Apple silicon because of its small caches and slower memory] → Measure there before changing the default; keep units compact.
- [An operating system forbids executable memory, as hardened Linux systems or a signed macOS binary without the entitlement may] → `auto` falls back to the interpreter; `on` says why it cannot run.
- [Code written but not visible to the instruction cache fails only on some processors] → A test overwrites and re-executes code memory; it runs in CI on AArch64 Linux and on a Raspberry Pi.
- [Collections fall at other instructions than with the interpreter] → Allowed by the specification, but failures get harder to reproduce; `--jit off` gives the old behavior.
- [`emulator.yml` has not passed on all platforms yet] → `verify-emulator-platforms` comes first, or its CI part is done together with task group 2.

## Migration Plan

Nothing changes for programs or files. The JIT compiler runs only with `--jit on` or `--jit auto`. When `verify-emulator-platforms` has made `auto` the default, `--jit off` gives the interpreter back.

## Open Questions

- Threshold and unit size are 16 and 64 after measurements on Apple silicon (`docs/dev/emulator.md` §7.6); to be checked on a Raspberry Pi.
- Whether native code should put dropped stack quads that it does not reuse directly on the free list. That would save collections, since the interpreter leaves them as garbage.
- Which Raspberry Pi model is available for the checks. The Pi 3 has the slowest processor and would be the hardest test.
