## Why

Every run of `furca-emu --jit on` compiles the same native code again. The Furca compiler is started once for each module, always from the same image, and for a small module a quarter of the CPU time goes into compiling native code, and more into interpreting code until it is hot. A prototype that keeps the native code in a file saved 33 % of the CPU time of compiling `text.furca`, 25 % for `token.furca` and 12 % for `resolve.furca`, 0.05 to 0.2 s each.

The gain is limited to short runs: linking the linker, which takes 4 s, gained less than 1 %.

## What Changes

- Add the option `--jit-cache DIR` to `furca-emu`. Without it, nothing is read or written.
- At its first native entry point, a run takes over the native code that an earlier run left in DIR for the same ROM, made by the same build of the emulator.
- At its end, a run that compiled much new code writes it back, so that the cache grows over several runs.
- A cache file that is damaged, of another build or for another ROM is ignored; the run then compiles as today.
- Files that somebody else could have written are never executed: DIR and its files must belong to the user and be writable by nobody else, and DIR must be out of reach of the program's file-system device.
- Old files are deleted when DIR holds more than 16.
- With `--stats`, print a line on what was loaded and written.
- Raise the limit of native code from 16 to 32 MiB: the code for all modules of the toolchain takes 15 MB.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `emulator-jit`: native code may come from a cache; when it is valid, who may write it, when it is written, and what it may cost.
- `emulator-cli`: the option `--jit-cache` and the additional statistics line.

## Non-goals

- A cache that is on by default, or that `furca-compile`, `furca-link` or the CI switch on. Users can pass the option through `FURCA_COMPILE_OPTIONS`.
- Compiling a program completely before it runs, or shipping native code with an image.
- Sharing a cache between users, computers or builds of the emulator.
- Caching for programs whose ROM changes while they run, beyond the code for the ROM at the start.
- Faster long runs.

## Impact

- `emu/`: the interface of the JIT compiler, a new part of `ufork_jit` for the files, the options and the statistics; the build, which must give the emulator a build id on Linux.
- `emu/tests`, `emu/fuzz`: runs with a warm cache compared with the interpreter; damaged files.
- `emu/tools/bench.sh`, `docs/dev/emulator.md`.
- Requires `allow-native-code-with-several-handlers`, whose cost table is part of the native code.
- No new dependency; no change to the compiler, the linker or the object format.
