## Why

`furca-emu` interprets about 26 million instructions per second on an Apple M3 Pro. Since the Furca compiler and linker run in it, bootstrapping takes about half an hour, and compiling one large module most of a minute. The emulator was designed to grow into a virtual machine with a JIT compiler for Raspberry Pi computers (emulator design §7.5). With the self-hosted toolchain in daily use, that step now pays off.

## What Changes

- Add a JIT compiler that translates hot uFork instructions in ROM into AArch64 machine code while a program runs.
- Support three hosts, all 64-bit ARM: macOS on Apple silicon, Raspberry Pi 3, 4 and 5 with 64-bit Raspberry Pi OS, and other AArch64 Linux systems.
- Keep the interpreter as the reference. It runs cold code, the instructions that the JIT does not translate, every error, and all hosts without a JIT.
- Keep programs' results unchanged: output, order of events, signals, quotas and abort reports are the same with and without the JIT.
- Add `--jit auto|on|off` to `furca-emu`. `auto` uses the JIT where the host supports it. The default is `off` until `verify-emulator-platforms` has checked Linux and a Raspberry Pi.
- With `--stats`, print a second line about native code when the JIT is active.
- Let the garbage collector's check inside a long transaction fall at the end of a path of native code, slightly after 256 instructions.
- Test the JIT against the interpreter: every instruction test runs both ways, a fuzz target compares the two, and the bootstraps run with the JIT.

## Capabilities

### New Capabilities

- `emulator-jit`: which code is compiled and when, which hosts are supported, equivalence with the interpreter, executable memory, and the lifetime of native code.

### Modified Capabilities

- `emulator-cli`: the option `--jit` and the additional statistics line.
- `ufork-garbage-collection`: when the collector may run while native code executes.

## Non-goals

- Code for x86-64 or 32-bit ARM. x86-64 hosts keep the interpreter; the design leaves room for another backend.
- An optimizing compiler: no inlining across units, no type feedback, no register allocation across units.
- Translating `actor`, `sponsor`, `end`, `dict` and `deque`; the interpreter executes them.
- Running several continuations in parallel.
- Caching native code on disk between runs.
- Debug information for native code.
- Changes to the object format, the compiler or the linker.

## Impact

- `emu/`: a new library `ufork_jit`; an interface for native code in `ufork_core`; the run loop, the decoded-instruction cache, the options and the statistics.
- `emu/tests`, `emu/fuzz`, `.github/workflows/emulator.yml`: runs with the JIT on AArch64 Linux and macOS.
- `docs/dev/emulator.md`: §1, §3, §7.5, §10 and §13.
- No new dependency at run time (decision P9).
- The checks on Linux and on a Raspberry Pi, and the switch of the default to `auto`, are tasks of `verify-emulator-platforms`.
