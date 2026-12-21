# Unit tests of uFork `vm/rs` at commit `9401339`

The emulator ports the unit tests of uFork's Rust VM, so that the C++ port
is checked against the same cases. "Width" marks a test whose expectations
depend on the 32-bit words of `vm/rs`; its port states the 64-bit
expectation instead.

| Rust test | File | Width | Port | Group |
|-----------|------|-------|------|-------|
| `zero_fix_value_roundtrips` | `any.rs` | — | `ported_rust_test.cpp` | 33 |
| `positive_fix_value_roundtrips` | `any.rs` | — | `ported_rust_test.cpp` | 33 |
| `negative_fix_value_roundtrips` | `any.rs` | — | `ported_rust_test.cpp` | 33 |
| `cast_fix_to_ofs` (should panic) | `any.rs` | — | not ported: `Word::ofs()` of a fixnum is defined (no panic in C++); covered by the type predicates | — |
| `ptr_is_distinct_from_cap` | `any.rs` | — | `ported_rust_test.cpp` | 33 |
| `base_types_are_32_bits` | `core.rs` | yes: sizes 4/4/4/4/16 become 4/8/8/8/32 (`Error` stays 32-bit) | `ported_rust_test.cpp` | 33 |
| `core_initialization` | `core.rs` | — | `ported_rust_test.cpp` | 33 |
| `basic_memory_allocation` | `core.rs` | — | `ported_rust_test.cpp` | 33 |
| `dict_operations` | `core.rs` | — | `ported_rust_test.cpp` | 33 |
| `deque_operations` | `core.rs` | — | `ported_rust_test.cpp` | 33 |
| `instruction_smoke_test` | `core.rs` | — | `ported_rust_test.cpp` | 33 |
| `run_loop_terminates` | `core.rs` | — | `ported_rust_sched_test.cpp` | 34 |
| `run_loop_aborts` | `core.rs` | — | `ported_rust_sched_test.cpp` | 34 |
| `gc_before_and_after_run` (fib 6) | `core.rs` | — | `ported_rust_sched_test.cpp`; the collector call is added with the collector (group 35) | 34 |
| `recover_from_resource_exhaustion` | `core.rs` | yes: the signals are built as raw 32-bit words (`DIR_RAW \| E_MEM_LIM`); the port compares with the 64-bit fixnums `fix(E_MEM_LIM)` etc. | `ported_rust_sched_test.cpp` | 34 |
| `device_operations` | `core.rs` | — | with the blob device (group 47) | 47 |
| `blob_dev_can_be_statically_allocated` | `blob_dev.rs` | — | not ported: a Rust `const` check without a C++ counterpart | — |
| `fail_dev_always_fails` | `fail_dev.rs` | — | not ported: the emulator has no fail device | — |
| `null_dev_always_succeeds` | `null_dev.rs` | — | not ported: the emulator has no null device | — |
