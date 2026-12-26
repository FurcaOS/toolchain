## Why

Whoever compiles source text from strangers, as a cloud service does, needs a compiler that hostile input cannot hang or crash, and that never writes wrong code silently. Today only hand-written cases test this. A few minutes of probing found five errors:

- `type A = B` with `type B = A` keeps the compiler running forever.
- String literals as patterns never match, with and without `--optimize`.
- A method of a protocol, called on a value of a type parameter, ends in an internal error.
- A default method of a protocol is refused for records.
- 20 KB of random bytes give 8,135 errors and 6.8 MB of messages.

## What Changes

- **Fuzzing with valid programs:** a generator in C++ writes random Furca programs and computes what each must print.
- **Differential testing:** each program is built for debugging and for release, with and without `--optimize`, and runs with and without the JIT compiler. All eight outputs must equal the computed one. Comparing builds alone is not enough: all of them share one front end, and agree on the wrong result for string patterns.
- **Fuzzing with invalid input:** changed and random sources, and damaged objects of imported modules. The compiler must end within fixed limits, with diagnostics or an object, never with an internal error.
- **Tests of the defenses in compiled programs:** forged messages, capabilities, functions and list indexes must be stopped in all eight variants. These are uFork's counterparts of stack protection, control-flow integrity and ASLR.
- **Everything that the tests find is fixed in this change**, each with a small regression case. The change is done when an hour of testing with new seeds finds nothing.
- The compiler rejects cyclic type aliases, and stops after 100 errors.
- The compiler workflow runs a short version with fixed seeds.
- `compile/README.md` explains how to compile untrusted sources.

## Non-goals

- Stack protectors, control-flow integrity or ASLR as such: uFork has no writable return addresses and no addresses that a program could guess.
- Csmith and YARPGen, which write C and C++.
- Fuzzing guided by coverage.
- Fuzzing the linker, the assembler and `furca-docc`. The emulator has its own fuzz targets.
- Running programs for `js`, `rust` and `fpga`; they are only compiled.

## Capabilities

### New Capabilities

- `compiler-security-tests`: the generator, the comparison of builds, invalid input, the defenses of compiled programs, and the handling of findings.

### Modified Capabilities

- `furca-semantic-analysis`: cyclic type aliases are errors.
- `furca-compiler-cli`: limited diagnostics, and an end for every input.

## Impact

- New: `compile/fuzz/` with the generator, the scripts, regression cases and attack programs. It needs a C++20 compiler, as the emulator does.
- `compile/furca/`: the fixes. Their number is unknown until the tests have run.
- `docs/dev/grammar.md`: the rule on cyclic aliases.
- `.github/`: one more part of the compiler workflow. This needs the change `split-compiler-workflow` first.
