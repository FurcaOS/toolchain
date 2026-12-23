## MODIFIED Requirements

### Requirement: When to collect
The garbage collector SHALL run only between instructions: after a commit or an abort, every 256 instructions of a transaction that is still running, and before `run_loop` returns, each time only when the free quads are fewer than a configured share of RAM, default one eighth. After a collection that left fewer free than that share, the next SHALL wait until RAM has grown by another share. When RAM is within a share of its maximum, the next SHALL instead wait until half of the quads that the last collection left available, free or by growth, are used, or until no more are left than 256 instructions may allocate. It SHALL never run inside an instruction. While native code of the JIT compiler executes, the check after 256 instructions SHALL happen at the next boundary between native blocks, at most 64 instructions later; the state of the continuation SHALL be in RAM then, and the margin near the maximum SHALL cover these instructions too.

#### Scenario: No collection mid-instruction
- **WHEN** an instruction allocates and the free list is empty
- **THEN** RAM grows, the instruction completes, and the collector runs only at a later check between instructions

#### Scenario: Long transaction collected
- **WHEN** a transaction runs a loop that makes garbage on every round, with RAM limited to 256 quads
- **THEN** the collector runs between its instructions, and the transaction runs on without `E_NO_MEM`

#### Scenario: Large live heap near the maximum
- **WHEN** a transaction makes garbage in a loop while 60000 quads are live and RAM is limited to 65536 quads
- **THEN** the collector runs, but at fewer than a quarter of the checks between instructions, and the transaction runs on without `E_NO_MEM`

#### Scenario: Long transaction in native code
- **WHEN** a transaction runs a compiled loop that makes garbage on every round, with RAM limited to 4096 quads
- **THEN** the collector runs at boundaries between native blocks, everything that the loop still uses survives, and the transaction runs on without `E_NO_MEM`
