# ufork-garbage-collection Specification

## Purpose

The emulator's garbage collector and the unloading of shared objects that it drives, as emulator design §8 and addendum A §10.2 describe.

## Requirements

### Requirement: When to collect
The garbage collector SHALL run only between instructions: after a commit or an abort, every 256 instructions of a transaction that is still running, and before `run_loop` returns, each time only when the free quads are fewer than a configured share of RAM, default one eighth. After a collection that left fewer free than that share, the next SHALL wait until RAM has grown by another share. When RAM is within a share of its maximum, the next SHALL instead wait until half of the quads that the last collection left available, free or by growth, are used, or until no more are left than 256 instructions may allocate. It SHALL never run inside an instruction. While native code of the JIT compiler executes, the check after 256 instructions SHALL happen at the next end of a path of native code, at most 64 instructions later; the state of the continuation SHALL be in RAM then, and the margin near the maximum SHALL cover these instructions too.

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
- **THEN** the collector runs between paths of native code, everything that the loop still uses survives, and the transaction runs on without `E_NO_MEM`

### Requirement: Mark and sweep
The collector SHALL be a non-moving, stop-the-world mark and sweep with the roots of uFork's `vm.md`: the reserved RAM with the queues, the device actors and the root sponsor, the `STUB_T` chain, and the words that devices hold for the host. Sweeping SHALL link every unmarked RAM quad into the free list of the memory descriptor.

#### Scenario: Unreachable actor collected
- **WHEN** an actor that no event, actor or device refers to exists and the collector runs
- **THEN** its quads are on the free list afterwards

#### Scenario: Pending timer event survives
- **WHEN** the timer device holds a message to deliver in one second and the collector runs
- **THEN** the message and its target are not collected

### Requirement: RAM growth and exhaustion
An allocation that finds no free quad SHALL grow RAM, and when RAM is at its configured maximum it SHALL give `E_NO_MEM`, which goes into the sponsor's signal; for the root sponsor, `run_loop` SHALL return it. Quads that handlers allocated ahead of their turn SHALL NOT count toward the maximum until that turn; there SHALL be at most an eighth of the maximum of them.

#### Scenario: RAM full
- **WHEN** a program keeps allocating reachable quads under the root sponsor with `--ram-max 65536`
- **THEN** `run_loop` returns `E_NO_MEM`

#### Scenario: Handlers ahead near the maximum
- **WHEN** a program with several computing actors runs with the smallest `--ram-max` with which it ends without `E_NO_MEM` under `--jit off`
- **THEN** it also ends without `E_NO_MEM` under `--jit on`

### Requirement: Dropped proxies
When the collector frees a proxy quad, it SHALL tell the device that made it through `drop_proxy`.

#### Scenario: Blob released
- **WHEN** the last reference to a blob proxy is dropped and the collector runs
- **THEN** the blob device frees the host bytes of that blob

### Requirement: Unloading shared objects
While marking, the collector SHALL record each loaded file into whose ROM range a word in RAM points. After the sweep, a dynamic file that no word points into and that no loaded file needs through `DT_NEEDED` SHALL be unloaded: removed from the load map, the module map, the symbol map and the build ids, its decoded instructions dropped, and its ROM range freed. Its tag blocks and the atoms it caused SHALL stay. Files SHALL be unloaded after the files that need them. A static image SHALL never be unloaded.

#### Scenario: Library unloaded after its last actor
- **WHEN** the only actor whose behavior lies in a library `examples.cell` is collected and no loaded file needs the library
- **THEN** the library is no longer in the load map, and its ROM range is free

#### Scenario: Needed library kept
- **WHEN** a program that needs `examples.cell` is still loaded
- **THEN** the library is not unloaded, even if no RAM word points into it

#### Scenario: Reloading after unloading
- **WHEN** an unloaded library is loaded again
- **THEN** it is copied and relocated anew for the base it is given, it keeps its placed tags, and running it gives the same results as before

#### Scenario: Static image stays
- **WHEN** a static image's program has no actor left and the collector runs
- **THEN** ROM is unchanged
