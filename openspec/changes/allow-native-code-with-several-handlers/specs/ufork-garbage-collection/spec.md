## MODIFIED Requirements

### Requirement: RAM growth and exhaustion
An allocation that finds no free quad SHALL grow RAM, and when RAM is at its configured maximum it SHALL give `E_NO_MEM`, which goes into the sponsor's signal; for the root sponsor, `run_loop` SHALL return it. Quads that handlers allocated ahead of their turn SHALL NOT count toward the maximum until that turn; there SHALL be at most an eighth of the maximum of them.

#### Scenario: RAM full
- **WHEN** a program keeps allocating reachable quads under the root sponsor with `--ram-max 65536`
- **THEN** `run_loop` returns `E_NO_MEM`

#### Scenario: Handlers ahead near the maximum
- **WHEN** a program with several computing actors runs with the smallest `--ram-max` with which it ends without `E_NO_MEM` under `--jit off`
- **THEN** it also ends without `E_NO_MEM` under `--jit on`
