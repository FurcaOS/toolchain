## MODIFIED Requirements

### Requirement: When to collect
The garbage collector SHALL run only between instructions: after a commit or an abort, every 256 instructions of a transaction that is still running, and before `run_loop` returns, each time only when the free quads are fewer than a configured share of RAM, default one eighth. After a collection that left fewer free than that share, the next SHALL wait until RAM has grown by another share, unless RAM is within a share of its maximum. It SHALL never run inside an instruction.

#### Scenario: No collection mid-instruction
- **WHEN** an instruction allocates and the free list is empty
- **THEN** RAM grows, the instruction completes, and the collector runs only at a later check between instructions

#### Scenario: Long transaction collected
- **WHEN** a transaction runs a loop that makes garbage on every round, with RAM limited to 256 quads
- **THEN** the collector runs between its instructions, and the transaction runs on without `E_NO_MEM`
