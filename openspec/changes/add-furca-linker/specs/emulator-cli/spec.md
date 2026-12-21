## MODIFIED Requirements

### Requirement: Options
The tool SHALL accept `--lib-path DIR` (repeatable), `--fs DIR` (repeatable, the directories that the file-system device may use; without it the device is not installed), `--rom-max N`, `--ram-max N` and `--ram-init N` in quads with the defaults 2^20, 2^22 and 2^16, `--quota MEMORY,EVENTS,CYCLES` with the defaults 2^20, 2^16 and 2^24, `--refill always|never` with the default `always`, `--max-steps N`, `--deterministic`, `--seed N` with the default 0, `--grant-all`, `--trace` and `--fail-on-abort`. An unknown option or a malformed value SHALL print the usage on standard error and exit with status 64.

#### Scenario: Bad number
- **WHEN** the user passes `--ram-max lots`
- **THEN** the tool names the option and the value, prints the usage, and exits with status 64

#### Scenario: Init above maximum
- **WHEN** `--ram-init` is larger than `--ram-max`
- **THEN** the tool reports both values and exits with status 64

#### Scenario: Missing fs directory
- **WHEN** the user passes `--fs` with a directory that does not exist
- **THEN** the tool names the directory and exits with status 64
