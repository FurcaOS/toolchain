## Why

A cloud service that compiles sources from strangers needs a compiler that hostile input cannot hang or crash, and that never writes wrong code silently. Only hand-written cases test this today. Short probing found these errors:

- `type A = B` with `type B = A` keeps the compiler running forever, and so do default values that need each other.
- Protocols that conform to each other are accepted, and so are modules that import each other in a circle.
- The cost of a chain of local variables grows with the square of its length.
- String literals as patterns never match, with and without `--optimize`.
- A method of a protocol, called on a value of a type parameter, ends in an internal error.
- A default method of a protocol is refused for records.
- 20 KB of random bytes give 8,135 errors and 6.8 MB of messages.

## What Changes

- **Fuzzing with valid programs:** a generator in C++ writes random programs and computes their output.
- **Differential testing:** each program is built in both profiles, with and without `--optimize`, and runs with and without the JIT compiler. All eight outputs must equal the computed one.
- **Fuzzing with invalid input:** changed and random sources, and damaged objects of imported modules. The compiler must end within fixed limits, never with an internal error.
- **Huge sources:** files of up to 1 MB in many shapes. The cost must grow about as fast as the size.
- **Cycles:** declarations of every kind that refer to each other, and import cycles over two to four modules, compile or give an error.
- **Defenses in compiled programs:** forged messages, capabilities, functions and list indexes must be stopped in all eight variants.
- **Everything that the tests find is fixed in this change**, each with a small regression case. It is done when an hour with new seeds finds nothing.
- The compiler rejects cyclic type aliases, default values, protocol conformances and imports, and stops after 100 errors.
- The compiler workflow runs a short version with fixed seeds.
- `compile/README.md` explains how to compile untrusted sources.

## Non-goals

- Stack protectors, control-flow integrity or ASLR as such: uFork has no writable return addresses and no addresses that a program could guess.
- Csmith and YARPGen, which write C; fuzzing guided by coverage.
- Fuzzing the linker, the assembler and `furca-docc`. The emulator has its own fuzz targets.
- Running programs for `js`, `rust` and `fpga`.

## Capabilities

### New Capabilities

- `compiler-security-tests`: generated programs, invalid input, huge sources, cycles, attacks, and the handling of findings.

### Modified Capabilities

- `furca-semantic-analysis`: cyclic aliases, default values, protocol conformances and imports are errors.
- `furca-compiler-cli`: limited diagnostics, an end for every input, and bounded cost.

## Impact

- New: `compile/fuzz/` with the generator, the scripts, regression cases and attack programs.
- `compile/furca/`: the fixes.
- `docs/dev/grammar.md`: the rules on cycles.
- `.github/`: one more part of the compiler workflow.
