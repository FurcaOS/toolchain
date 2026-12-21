# ufork-execution Specification

## Purpose

Executing uFork instructions with 64-bit words: the run loop, instructions, transactions, sponsors and quotas, and the decoded-instruction cache, as emulator design §7 describes.

## Requirements

### Requirement: Word encodings
A word SHALL be 64 bits with its type in the top bits: a fixnum *n* SHALL be `0x8000_0000_0000_0000 | (n & 0x7FFF_FFFF_FFFF_FFFF)` for *n* from −2^62 to 2^62 − 1, a ROM pointer `^q` SHALL be *q* below 2^60, a RAM pointer SHALL be `0x4000_0000_0000_0000 | r` and a capability `0x6000_0000_0000_0000 | r`, with *r* below 2^60. The patterns with the top bits `0001`, `0010`, `0011`, `0101` and `0111` SHALL never be made, and an instruction that meets one SHALL treat it as a value of none of the types it needs.

#### Scenario: Negative fixnum
- **WHEN** the fixnum −1 is encoded
- **THEN** the word is 0xFFFF_FFFF_FFFF_FFFF, and decoding it gives −1

#### Scenario: Capability of a device
- **WHEN** the machine makes the capability of the actor at RAM offset 6
- **THEN** the word is 0x6000_0000_0000_0006

### Requirement: Memory
ROM and RAM SHALL be arrays of quads of four words. ROM SHALL have a configured maximum, default 2^20 quads, and SHALL never be written by an instruction. RAM SHALL start at a configured size, default 2^16 quads, keep the reserved RAM of uFork's `vm.md` at offsets 0 to 15, and grow up to a configured maximum, default 2^22 quads. Every access SHALL go through one bounds-checked accessor that turns an offset outside memory into `E_BOUNDS`.

#### Scenario: Out-of-bounds read
- **WHEN** an instruction reads a field of a RAM pointer past the end of RAM
- **THEN** the transaction aborts, the audit function receives `E_BOUNDS`, and the host process does not crash

### Requirement: Run loop
`run_loop(limit)` SHALL follow uFork's `run_loop.md` and `scheduler.md`: each iteration executes one instruction of the continuation at the head of the continuation queue and then dispatches one event, with actor inboxes and the waiting queues of suspended sponsors. When both queues are empty, it SHALL wait for pending host work of the devices and continue, or, with none pending, collect garbage and return `E_OK`. It SHALL return after `limit` iterations when `limit` is not zero.

#### Scenario: Idle machine
- **WHEN** the event and continuation queues are empty and no device has pending work
- **THEN** `run_loop` returns `E_OK`

#### Scenario: Step limit
- **WHEN** `run_loop(10)` runs a program that loops forever under a refilled root sponsor
- **THEN** it returns after 10 iterations, and the machine reports that the limit, not idleness, ended the run

### Requirement: Instruction decoding
An instruction SHALL be a quad whose T field is `#instr_t`, with the op-code fixnum in X, decoded by the op-codes of uFork's `any.rs`: `debug` 0, `jump` 1, `push` 2, `if` 3, `typeq` 5, `eq` 6, `assert` 7, `sponsor` 8, `actor` 9, `dict` 10, `deque` 11, `alu` 13, `cmp` 14, `end` 15, `quad` 16, `pair` 17, `part` 18, `nth` 19, `pick` 20, `roll` 21, `dup` 22, `drop` 23, `msg` 24 and `state` 25. Qualified op-codes SHALL take the qualifiers of base §4.1 (draft 1.2). Qualifiers and index operands SHALL be whole fixnums, as in `core.rs`. Continuing at a quad that is not an instruction SHALL give `E_NOT_EXE`; an unknown op-code, an unknown qualifier of `dict`, `deque`, `actor`, `end` or `sponsor`, or an index operand outside −32 to 31, SHALL give `E_BOUNDS`, while `alu` and `cmp` with an unknown qualifier SHALL push `#?`. Errors other than `E_MEM_LIM`, `E_CPU_LIM`, `E_MSG_LIM`, `E_STOP` and `E_NO_MEM` SHALL abort the transaction, consume the event and go to the audit function, as in `core.rs`.

#### Scenario: Not an instruction
- **WHEN** the instruction pointer of a continuation points to a `#pair_t` quad
- **THEN** the transaction aborts and the audit function receives `E_NOT_EXE`

#### Scenario: Unknown op-code
- **WHEN** an event runs `[#instr_t, +4, #?, #?]`
- **THEN** the transaction aborts and the audit function receives `E_BOUNDS`

#### Scenario: End abort
- **WHEN** an event runs `[#instr_t, end, -1, #?]`
- **THEN** the transaction aborts, as the qualifier −1 of base §4.1 says

### Requirement: Instruction semantics
Each instruction SHALL behave as uFork's `vm.md` and `core.rs` define it, with `core.rs` deciding where they differ, including the ignorable errors of `errors.md`: an operation that cannot produce its value SHALL produce `#?`, and popping an empty stack SHALL give `#?`.

#### Scenario: Operand of the wrong type
- **WHEN** `alu add` meets `#nil` as an operand
- **THEN** it pushes `#?` and execution continues

#### Scenario: Stack underflow
- **WHEN** `drop 1` runs on an empty stack, followed by `push +1`
- **THEN** the stack holds `+1` and no error is signalled

### Requirement: 63-bit arithmetic
`alu add`, `sub` and `mul` SHALL wrap around modulo 2^63 into the fixnum range, computed without signed overflow in C++. `alu div` SHALL pop the dividend and the divisor and push the Euclidean remainder and then the quotient, and `#? #?` for a divisor of 0 or an operand that is not a fixnum. `lsl` SHALL shift in zeros, `lsr` SHALL shift in zeros from bit 62, `asr` SHALL copy bit 62, and `rol` and `ror` SHALL rotate through 63 bits; shifts by 63 or more SHALL give 0, or −1 for `asr` of a negative number, rotations SHALL take the count modulo 63, and the result SHALL not depend on the count's size for its running time. `cmp` SHALL compare 63-bit fixnums.

#### Scenario: Overflow wraps
- **WHEN** `alu add` adds +1 to 2^62 − 1
- **THEN** it pushes −2^62

#### Scenario: Euclidean division
- **WHEN** `alu div` divides −7 by +2
- **THEN** it pushes the remainder +1 and then the quotient −4, leaving the quotient on top (`n d → r q`, as the `alu` section of `vm.md` gives it)

#### Scenario: Division by zero
- **WHEN** `alu div` divides +5 by 0
- **THEN** it pushes `#?` and `#?`

#### Scenario: Long shifts
- **WHEN** `alu lsl` shifts +1 by 63, and `alu asr` shifts −1 by 2^40
- **THEN** it pushes 0 and −1, without looping per bit

#### Scenario: Rotation through bit 62
- **WHEN** `alu ror` rotates +1 by 1, and `alu rol` rotates +1 by 64
- **THEN** it pushes −2^62 and +2

### Requirement: Transactions
Each event SHALL run as a transaction: the effects of `actor send`, `post`, `create` and `become` SHALL be held until `end commit`, which applies them, and SHALL be discarded by `end abort` or by an error that ends the event.

#### Scenario: Abort discards sends
- **WHEN** an event sends a message and then runs `end abort`
- **THEN** no event for that message reaches the event queue, and the actor's behavior is unchanged

### Requirement: Sponsors and quotas
The machine SHALL charge quotas as `core.rs` charges them: cycles per instruction, memory per allocated quad, and one event per dispatched event. A depleted quota SHALL set the sponsor's signal to `E_CPU_LIM`, `E_MEM_LIM` or `E_MSG_LIM` and suspend the event as `sponsor.md` describes. The root sponsor SHALL be refilled whenever the run loop starts under `Refill::Always`, and under `Refill::Never` its error signal SHALL be returned to the host. Error codes SHALL be those of `lib.rs`, `E_OK` 0 to `E_ABORT` −16.

#### Scenario: Runaway program under a fixed quota
- **WHEN** a loop runs under the root sponsor with 1000 cycles and `Refill::Never`
- **THEN** `run_loop` returns `E_CPU_LIM`

### Requirement: Audit of aborts
The machine SHALL report each aborted transaction to the function set with `set_audit_fn`, with the error (`E_ABORT` for `end abort`), the reason (the popped value for `end abort`, otherwise the error as a fixnum), the actor and the event.

#### Scenario: Generated abort
- **WHEN** a pattern fails in the hello image without a debug capability
- **THEN** the audit function receives the reason `#pattern,^0017`

### Requirement: Decoded-instruction cache
The machine SHALL keep, for each ROM quad, the instruction decoded at its first execution, with room for a pointer to native code, and SHALL let the configuration switch the cache off. The cache SHALL NOT change any result, and SHALL be cleared for a ROM range when the range is freed.

#### Scenario: Cache is transparent
- **WHEN** the unit tests of the instructions run with the cache switched on and off
- **THEN** every result, signal and quota is the same
