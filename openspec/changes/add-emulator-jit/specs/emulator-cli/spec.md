## MODIFIED Requirements

### Requirement: Options
The tool SHALL accept `--lib-path DIR` (repeatable), `--fs DIR` (repeatable, the directories that the file-system device may use; without it the device is not installed), `--rom-max N`, `--ram-max N` and `--ram-init N` in quads with the defaults 2^20, 2^22 and 2^16, `--quota MEMORY,EVENTS,CYCLES` with the defaults 2^20, 2^16 and 2^24, `--refill always|never` with the default `always`, `--max-steps N`, `--deterministic`, `--seed N` with the default 0, `--grant-all`, `--trace`, `--stats`, `--fail-on-abort` and `--jit auto|on|off` with the default `auto`. `auto` SHALL use the JIT compiler where the host supports it and the interpreter otherwise, `on` SHALL demand it, and `off` SHALL use the interpreter alone. An unknown option or a malformed value SHALL print the usage on standard error and exit with status 64. `--jit on` SHALL do the same on a host without a JIT compiler or executable memory, and together with `--trace`.

#### Scenario: Bad number
- **WHEN** the user passes `--ram-max lots`
- **THEN** the tool names the option and the value, prints the usage, and exits with status 64

#### Scenario: Init above maximum
- **WHEN** `--ram-init` is larger than `--ram-max`
- **THEN** the tool reports both values and exits with status 64

#### Scenario: Missing fs directory
- **WHEN** the user passes `--fs` with a directory that does not exist
- **THEN** the tool names the directory and exits with status 64

#### Scenario: JIT demanded on an unsupported host
- **WHEN** the user passes `--jit on` on an x86-64 host
- **THEN** the tool says that this host has no JIT compiler, prints the usage, and exits with status 64

#### Scenario: JIT and trace
- **WHEN** the user passes `--trace` without `--jit`
- **THEN** the interpreter runs the program, and the trace is complete

### Requirement: Statistics
With `--stats`, the tool SHALL print one line on standard error after the run: `furca-emu: ` followed by the steps of the run loop, the instructions executed and the garbage collections, as `N steps, M instructions, K garbage collections`. When the JIT compiler was active, a second line SHALL follow: `furca-emu: ` and `P native instructions, U units compiled, B bytes of native code`, where P is the part of M that native code executed.

#### Scenario: Counting a run
- **WHEN** the hello image is run with `--stats`
- **THEN** standard error shows `#hello` and then a line with the steps, the instructions and the collections of the run

#### Scenario: Counting with the JIT compiler
- **WHEN** a hot loop runs with `--stats --jit on`
- **THEN** the second line shows more than 0 native instructions, and the first line shows the same steps and instructions as with `--jit off`

#### Scenario: Counting without the JIT compiler
- **WHEN** a program runs with `--stats --jit off`
- **THEN** standard error has only the first line
