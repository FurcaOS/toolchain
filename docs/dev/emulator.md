# Furca emulator design

Status: draft 1.1 (2026-12-21). Draft 1.0 records the decisions on the proposals of draft 0.2 (§13) and what the first implementation, in `emu/`, found. Draft 1.1 adds the host device slot with the file-system device (§9.2) and the option `--fs` (§10.2). Written against the uFork sources and documentation at commit `9401339` (2026-12-09) of <https://github.com/organix/uFork>, draft 1.3 of the [Furca object format](object-format.md) ("base §n"), draft 0.3 of its [addendum A](object-format-dynamic.md) ("addendum §n") and draft 1.2 of the [Furca grammar](grammar.md).

This document designs `furca-emu`, a program that loads uFork ELF files with 64-bit words and runs them with an interpreter and, on 64-bit ARM, a JIT compiler. It is the reference implementation of the machine `Vm.Os` (grammar §8.8): it boots static images (base §7) and, acting as a minimal operating system, loads dynamic programs and shared libraries (addendum A). It is written in C++, because it is meant to grow into the virtual machine that runs the operating system on Raspberry Pi computers. §13 lists the decisions, and the one proposal that is still open.

## Contents

1. [Scope](#1-scope)
2. [Design basis](#2-design-basis)
3. [Architecture](#3-architecture)
4. [Words and memory](#4-words-and-memory)
5. [Loading static images](#5-loading-static-images)
6. [Loading shared objects](#6-loading-shared-objects)
7. [Execution](#7-execution)
8. [Garbage collection and unloading](#8-garbage-collection-and-unloading)
9. [Devices](#9-devices)
10. [Host interface](#10-host-interface)
11. [Testing](#11-testing)
12. [Phases](#12-phases)
13. [Decisions](#13-decisions)

[vm.md]: https://github.com/organix/uFork/blob/main/docs/vm.md
[boot.md]: https://github.com/organix/uFork/blob/main/docs/boot.md
[run_loop.md]: https://github.com/organix/uFork/blob/main/docs/run_loop.md
[scheduler.md]: https://github.com/organix/uFork/blob/main/docs/scheduler.md
[sponsor.md]: https://github.com/organix/uFork/blob/main/docs/sponsor.md
[errors.md]: https://github.com/organix/uFork/blob/main/docs/errors.md
[gc.md]: https://github.com/organix/uFork/blob/main/docs/gc.md
[testing.md]: https://github.com/organix/uFork/blob/main/docs/testing.md
[clock_dev.md]: https://github.com/organix/uFork/blob/main/docs/clock_dev.md
[timer_dev.md]: https://github.com/organix/uFork/blob/main/docs/timer_dev.md
[io_dev.md]: https://github.com/organix/uFork/blob/main/docs/io_dev.md
[blob_dev.md]: https://github.com/organix/uFork/blob/main/docs/blob_dev.md
[random_dev.md]: https://github.com/organix/uFork/blob/main/docs/random_dev.md
[host_dev.md]: https://github.com/organix/uFork/blob/main/docs/host_dev.md
[fs_dev.md]: https://github.com/organix/uFork/blob/main/docs/fs_dev.md
[core.rs]: https://github.com/organix/uFork/blob/main/vm/rs/src/core.rs
[lib.rs]: https://github.com/organix/uFork/blob/main/vm/rs/src/lib.rs
[any.rs]: https://github.com/organix/uFork/blob/main/vm/rs/src/any.rs
[dev.asm]: https://github.com/organix/uFork/blob/main/lib/dev.asm
[guidelines]: https://isocpp.github.io/CppCoreGuidelines/CppCoreGuidelines
[catch2]: https://github.com/catchorg/Catch2

## 1. Scope

| In scope | Out of scope, for now |
|---|---|
| ELF files with 64-bit words: static images (`ET_EXEC`, base §7), dynamic programs and shared libraries (`ET_DYN`, addendum A) | 16-bit and 32-bit words; the FPGA and the playground run those |
| An interpreter with the semantics of uFork's processor ([vm.md], [core.rs]) for 63-bit fixnums | — |
| A JIT compiler for AArch64, on Linux and macOS (§7.6) | JIT compilers for other processors; there the interpreter runs everything |
| Sponsors, the event scheduler, transactions, and a garbage collector that also unloads shared objects (addendum §10.2) | A debugger: DWARF is not read. Aborts are reported with ELF symbols only (§10.3) |
| The core devices debug, clock, timer, I/O, random and blob | The host device with dynamic devices, and the file system, TCP and AWP devices |
| A command-line tool and a C++ library to embed the machine, for Linux on AArch64 (Raspberry Pi) and x86-64, and for macOS | RAM snapshots, signatures, a GUI, Windows, 32-bit ARM |

## 2. Design basis

| Fact | Consequence for the emulator |
|---|---|
| The emulator is meant to become the virtual machine of the operating system, with a JIT compiler, on Raspberry Pi computers, whose 64-bit models run AArch64. | C++, which a JIT needs for writing and running native code without a runtime in between. AArch64 Linux is a first-class target from the first phase (§3.1). The interpreter's inner loop has no virtual calls and no allocation per instruction, and its decoded-instruction cache is where native code attaches (§7.5, §7.6). |
| uFork's semantics are defined by [vm.md] and implemented by the Rust virtual machine [core.rs], with 32-bit words, an 8K-quad ROM and a 4K-quad RAM in fixed arrays. | The emulator is a new implementation, not a fork: it keeps the semantics of [core.rs] and changes the word width, the memory sizes and the loading. Where [vm.md] and [core.rs] differ, [core.rs] decides, because it is what programs are tested against. |
| A word's type is in its top bits whatever its width ([vm.md]); base §4.1 defines 64-bit fixnums and ROM pointers. | One `Word(u64)` type with the encodings of §4.1. RAM pointers and capabilities never appear in files; base §4.1 defines their 64-bit encodings for debuggers, following the 32-bit ones (P2). |
| The base format makes a loader read only headers, program headers and notes (base §7.4); addendum A adds the dynamic section and the Furca tables (addendum §5, §8). | The loader reads exactly these. Section headers are read only for the optional `.symtab`, which improves abort reports (§10.3). |
| ROM never changes once loaded (base §7.2, addendum §10.1 step 9). | The interpreter has no path that writes ROM, and may cache decoded instructions per ROM quad (§7.5). |
| [core.rs] collects garbage after every transaction and before the machine idles, and marks its allocation inside an instruction with `FIXME! HOW DO WE ENSURE CONSISTENCY WHILE EXECUTING AN INSTRUCTION?` | The emulator collects only between instructions, after a transaction or during a long one, and grows RAM instead of collecting inside an instruction (§8, P3). |
| Addendum A unloads a file when the collector finds no ROM pointer into it (addendum §10.2). | The collector records, while it marks, which loaded files RAM points into (§8.2). |
| Device keys are fixed by [dev.asm]: debug 0, clock 1, timer 2, I/O 3, blob 4, random 5, host 11. Programs list the devices they need in `NT_FURCA_DEVICES` (base §7.3). | The boot message is a dictionary from these keys to device capabilities. The emulator grants the devices that the note lists (§9, P1). |

## 3. Architecture

### 3.1 Platform and toolchain

| Item | Choice |
|---|---|
| Language | C++23, as CMake's `CXX_STANDARD 23` sets it, limited to what GCC 12 and Clang 16 with their standard libraries implement: of the C++23 library, `std::expected`, `std::byteswap`, `std::to_underlying` and `std::unreachable`, but not `std::format` or `std::print` (P8) |
| Targets | Linux on AArch64: Raspberry Pi 3, 4, 5 and Zero 2 W with a 64-bit operating system; Linux on x86-64; macOS on AArch64 for development |
| Build | CMake 3.25 or later with `CMakePresets.json`: `dev` with AddressSanitizer and UndefinedBehaviorSanitizer, `release`, `aarch64-cross` with a toolchain file for `aarch64-linux-gnu`, and `fuzz` with Clang's libFuzzer. A Raspberry Pi builds natively with the same presets |
| Dependencies | none at run time besides the C++ standard library and POSIX. The ELF reader is written in the project rather than taken from `libelf`: ELF64 structures are few and fixed, and the linker and debugger will reuse the code. Tests use [Catch2][catch2] v3, fetched by CMake (P9) |
| Checks | `-Wall -Wextra -Wpedantic -Werror` in CI; `clang-tidy` with the `cppcoreguidelines-*`, `bugprone-*` and `performance-*` checks; `clang-format` |
| CI | every change builds and runs the tests, with those of the JIT compiler, on AArch64 Linux, with GCC 12 and with Clang 16. macOS, x86-64 Linux and the `aarch64-cross` preset are not covered by CI |

### 3.2 Libraries

A CMake project in `emu/` of the Furca repository:

| CMake target | Namespace | Content | Used later by |
|---|---|---|---|
| `ufork_word` | `ufork` | header only: `Word`, `Quad`, the encodings of §4.1, fixnum arithmetic with 63-bit wrap-around | every library, the compiler |
| `ufork_elf` | `ufork::elf` | reading and checking the files of the base format and addendum A, RELR decoding, and a writer for tests (§11.2) | the linker, the debugger |
| `ufork_core` | `ufork` | memory, sponsors, the scheduler, the interpreter, transactions, the garbage collector, the `Device` interface, and the interface `NativeCompiler`, behind which a JIT compiler works | the operating system |
| `ufork_jit` | `ufork::jit` | the JIT compiler (§7.6): the encoder `a64.hpp`, executable memory, the stack model and the compiler; on other processors only a function that says there is none | the operating system |
| `ufork_loader` | `ufork::loader` | the static and the dynamic loader: ROM allocation, symbols, atoms, tag blocks, relocations, the load map | the operating system |
| `ufork_devices` | `ufork::devices` | the core devices on a POSIX host: `clock_gettime`, `poll` on standard input, and `getrandom` on Linux or `arc4random_buf` on macOS | |
| `furca-emu` | | the command-line tool, with its own small option parser | |

```text
emu/
  CMakeLists.txt  CMakePresets.json
  cmake/aarch64-linux-gnu.cmake
  include/ufork/   word.hpp  elf/  core/  jit/  loader/  devices/  cli/
  src/             elf/  core/  jit/  loader/  devices/  cli/
  tests/           word/  elf/  core/  jit/  loader/  devices/  cli/  support/
  fuzz/            load_fuzz.cpp  run_fuzz.cpp  jit_fuzz.cpp
  tools/           bench.sh
```

`ufork_core` knows nothing of ELF; `ufork_loader` writes quads into it through a narrow interface. The machine is single-threaded: devices that wait for the host, such as the timer and console input, hand their results to the run loop through a queue (§9.1).

### 3.3 Coding rules

The code follows the [C++ Core Guidelines][guidelines]. The rules that shape the design most:

- **Resources** are owned by objects (R.1): `std::vector` for ROM and RAM, `std::unique_ptr` for devices, no owning raw pointers and no `new` or `delete` in the code (R.11).
- **Buffers** are passed as `std::span` (I.13, F.24): a file is `std::span<const std::byte>`.
- **Errors.** The errors of the machine, such as `E_CPU_LIM`, are values, because uFork's semantics put them into sponsors' signals ([run_loop.md]). Load errors are returned as `std::expected<T, LoadError>`: a bad file is an expected outcome, and the code will also run in places where exceptions may be switched off, such as the JIT runtime. This departs from the guidelines' preference for exceptions (E.2) on purpose (P10). Running out of host memory ends the process.
- **Integer arithmetic.** Fixnum arithmetic is done on `std::uint64_t` and then sign-extended from bit 62, so that a wrap-around is never signed overflow, which is undefined behaviour in C++ (ES.102, ES.103). Shift counts are checked before shifting, because shifting a 64-bit value by 64 or more is undefined too.
- **No casts** between bytes and words (ES.48): words are read with `std::memcpy` or `std::bit_cast` and converted with `std::byteswap` where `std::endian::native` is big.
- **Bounds.** Every access to ROM and RAM goes through one accessor that checks the offset and turns a bad one into `E_BOUNDS` ([lib.rs]). The words are validated when they are loaded (§5), so the check never fails for a correct machine, and it costs one compare.
- **Hot path.** `Word` is a trivially copyable value type with `constexpr` members; the interpreter dispatches with a `switch` on the decoded operation, and may later use computed `goto`, a GCC and Clang extension, behind a macro. Virtual functions are used only for devices, on the cold path.

### 3.4 Interface

The core interface keeps the names of [core.rs] where they exist:

```cpp
namespace ufork {

struct Word {                                   // §4.1; any bit pattern is a value
    std::uint64_t raw;
    [[nodiscard]] constexpr bool is_fix() const noexcept;
    [[nodiscard]] constexpr std::int64_t fix() const noexcept;
    [[nodiscard]] static constexpr Word from_fix(std::int64_t n) noexcept;
    friend constexpr bool operator==(Word, Word) noexcept = default;
};
using Quad = std::array<Word, 4>;

class Machine {
public:
    explicit Machine(const Config& config);
    Machine(const Machine&) = delete;
    Machine& operator=(const Machine&) = delete;

    void install_device(std::int64_t key, std::unique_ptr<Device> device);
    void set_audit_fn(std::function<void(const Machine&, const Audit&)> fn);
    [[nodiscard]] Signal run_loop(std::uint64_t limit);   // run_loop.md
    void inject_event(const HostEvent& event);            // from devices
};

}  // namespace ufork

namespace ufork::loader {

[[nodiscard]] std::expected<Boot, LoadError>
load_image(Machine& m, std::span<const std::byte> file);

[[nodiscard]] std::expected<Boot, LoadError>
load_program(Machine& m, std::span<const std::byte> file, LibraryResolver& libs);

}  // namespace ufork::loader
```

## 4. Words and memory

### 4.1 Words

A word is a `u64`, with the type in its top four bits, as the 32-bit `MSK_RAW` does ([lib.rs]):

| Value | Top bits | Encoding | Range |
|---|---|---|---|
| fixnum *n* | `1` | `0x8000_0000_0000_0000 \| (n & 0x7FFF_FFFF_FFFF_FFFF)` | −2^62 to 2^62 − 1 (base §4.1) |
| ROM pointer | `0000` | *q* | *q* below 2^60 (base §4.1) |
| RAM pointer | `0100` | `0x4000_0000_0000_0000 \| r` | *r* below 2^60 (base §4.1) |
| capability | `0110` | `0x6000_0000_0000_0000 \| r` | *r* below 2^60 (base §4.1) |

The patterns `0001`, `0010`, `0011`, `0101` and `0111` are never made; an instruction that meets one treats it like any other value that is not of the type it needs. The 32-bit encodings are the same with the masks of [lib.rs], and the names follow [vm.md]: `^` for pointers, `@` for capabilities.

A quad is `[Word; 4]`, 32 bytes, in host byte order. The loader converts the little-endian words of a file when it copies them (base §3.1).

### 4.2 ROM

ROM is a `Vec<Quad>` with a configured maximum (default 2^20 quads, 32 MiB; at most 2^60). Quads 0 to 15 are the reserved quads of [vm.md], which the emulator builds itself. A static image fills ROM from quad 0 (§5). In operating-system mode, the dynamic loader allocates ranges above quad 16 (§6.2).

### 4.3 RAM

RAM is a `Vec<Quad>` that starts at a configured size (default 2^16 quads) and grows, up to a configured maximum (default 2^22 quads, 128 MiB), when the free list is empty (§8.1). RAM offsets 0 to 15 are the reserved RAM of [vm.md]: the memory descriptor, the event and continuation queues, the device actors at `@6…02` to `@6…0D`, the root quota and the root sponsor. The emulator keeps them where [vm.md] puts them, so that the semantics of [core.rs] carry over without change.

## 5. Loading static images

`load_image` boots an image as base §7.4 describes, with these checks:

1. **Header.** `ELFCLASS64`, `ELFDATA2LSB`, `EM_UFORK` 0x5546, `e_type` `ET_EXEC`, `e_flags` 0, `e_entry` 0x200, the address of quad 16 (base §3.1).
2. **Program headers.** Exactly one `PT_LOAD` with `PF_X`, at the address 0, with `p_filesz` = `p_memsz`, a multiple of 32 bytes, and one `PT_NOTE`. Any other loadable segment is an error.
3. **Notes.** The target note has the machine 3, `Os`, the only `Vm` with 64-bit words (base §2), and a ROM capacity that the configured ROM meets. Every device of `NT_FURCA_DEVICES` must be installed.
4. **Copy.** The segment is copied into ROM from quad 0. Its quads 0 to 15 must equal the reserved quads.
5. **Validate.** Every word of the segment must be a fixnum or a ROM pointer below the top of the segment: nothing else can be in a file (base §4.1). Quad 16 must be an instruction. This catches truncated and corrupt files before anything runs, at the cost of one pass over the ROM.
6. **Boot.** As [boot.md] describes: the loader creates the bootstrap actor `[#actor_t, ^0010, #nil, #?]`, the boot message, which is the dictionary of the granted device capabilities (§9), and the bootstrap event, sponsored by the root sponsor, and puts the event on the event queue.

A static image owns the whole ROM, so a machine runs one static image, and no shared object besides it.

## 6. Loading shared objects

### 6.1 Operating-system mode

In operating-system mode, the emulator plays the part of the operating system of addendum A. It loads one or more dynamic programs, `ET_DYN` with `DF_1_PIE`, each with its libraries, and starts each one (addendum §10.1 step 10). Libraries are found by `DT_NEEDED` name as `<name>.so` in the directories of `--lib-path`, in order.

### 6.2 Loader state

| State | Type | Use |
|---|---|---|
| ROM allocator | free extents of ROM, first fit | the base *B* of each file, and quads for atoms |
| load map | one entry per file: name, build id, *B*, size, tag bases, its `DT_NEEDED` files, its modules | relocation, unloading, abort reports (addendum §11.2) |
| build ids | map from build id to load-map entry | loading a file once (addendum §10.1 step 2) |
| modules | map from module name to load-map entry | one copy of each module (addendum §10.1 step 4) |
| symbols | map from symbol name to word | resolving `.rela.dyn` |
| atoms | map from atom name to ROM pointer, and the pointer of `#:symbol_t` | atoms for the whole machine (addendum §6.3) |
| tags | set of intervals: fixed blocks below 2^29, placed blocks from 2^29 | tag blocks (addendum §6.2) |

### 6.3 Steps

`load_program` follows addendum §10.1. Each step is all or nothing: a failure undoes the allocations of the file and of the libraries that the same call loaded.

1. **Check** the header as §5 step 1, but with `ET_DYN`, any `e_entry`, and `DF_1_PIE` for a program; then the program headers of addendum §4.1, the dynamic section and the notes.
2. **Reuse** a file whose build id is loaded.
3. **Load libraries** depth first. A cycle is an error.
4. **Check modules** and interface hashes against `.furca.modules` and `.furca.needed`.
5. **Allocate** *B*. The ROM segment is copied into ROM only after step 9, so that a failed load leaves ROM as it was.
6. **Place tags.** Fixed blocks must not overlap others; placed blocks take the lowest free base from 2^29 (addendum §6.2).
7. **Make atoms** that the machine lacks, in the 64-bit form of base §5.4: `[symbol_t, name, #?, #?]` followed by one `[#pair_t, code point, next, #?]` per code point.
8. **Relocate.** Decode `.relr.dyn` and add *B* to each word that it names; then apply `.rela.dyn`: `R_UFORK_VALUE64`, `R_UFORK_TAG64` and `R_UFORK_RELATIVE64` (addendum §7). Any other type is an error. RELR decoding takes about twenty lines and is written in `ufork_elf`, together with its tests.
9. **Validate** the range as §5 step 5, with ROM pointers allowed anywhere in loaded ROM, then **copy** it into ROM.
10. **Seal and start.** Record the file in the load map; for a program, create its bootstrap actor with the behavior *B* + `e_entry` / 32 and send it its device dictionary (§9), sponsored by the root sponsor.

## 7. Execution

### 7.1 Run loop

`run_loop` follows [run_loop.md]: each iteration executes one instruction of the continuation at the head of the continuation queue, then dispatches one event from the event queue, as [scheduler.md] describes, with actor inboxes and the waiting queues of suspended sponsors. When both queues are empty, the loop asks the devices whether host work is pending, such as a timer or a console read; if so, it waits for the next host event and continues, otherwise it collects garbage (§8) and returns `E_OK`.

The root sponsor's policy comes from the configuration: `Refill::Always` tops up its quotas whenever the loop starts, as hosts usually do ([sponsor.md]); `Refill::Never` returns the error signal to the host, which tests use to stop runaway programs.

### 7.2 Instructions

An instruction is a quad whose T field is `#instr_t`; anything else is `E_NOT_EXE`. Its X field is an op-code, decoded by the groups of [vm.md]:

| Group | Op-codes ([any.rs]) | Operand |
|---|---|---|
| immediate | `debug` 0, `jump` 1, `push` 2, `if` 3, `typeq` 5, `eq` 6, `assert` 7 | the Y field |
| qualified | `sponsor` 8, `actor` 9, `dict` 10, `deque` 11, `alu` 13, `cmp` 14, `end` 15 | the Y field, a whole fixnum compared with the qualifiers of base §4.1: `end abort` is −1 |
| indexed | `quad` 16, `pair` 17, `part` 18, `nth` 19, `pick` 20, `roll` 21, `dup` 22, `drop` 23, `msg` 24, `state` 25 | the Y field, a fixnum from −32 to +31 |

Operands are whole fixnums, not bit fields, as in [core.rs]. An unknown op-code or qualifier and an index outside −32 to +31 fail with `E_BOUNDS`; `E_NOT_EXE` is only for continuing at a quad that is not an instruction. These errors, like all but the quota errors and `E_NO_MEM`, abort the transaction and go to the audit callback (§7.4) without setting the sponsor's signal.

The semantics of each instruction are those of [vm.md] and [core.rs], including the ignorable errors of [errors.md]: an operation that cannot produce its value produces `#?`, and a stack underflow pops `#?`. The 64-bit word changes only the arithmetic:

- `alu add`, `sub` and `mul` wrap around modulo 2^63, as [core.rs] wraps modulo 2^31.
- `alu div` gives the Euclidean quotient and remainder; division by 0 gives `#? #?` ([errors.md]).
- The shifts and rotations work on the 63 bits of the fixnum as `bitsr` in [core.rs] works on 31: `lsl` shifts in zeros, `asr` copies bit 62, `rol` and `ror` rotate through 63 bits. [core.rs] loops once per bit, so a count of 2^40 loops 2^40 times; the emulator computes the same result directly: shifts by 63 or more give 0 (or −1 for `asr` of a negative number), and rotations take the count modulo 63.
- Comparisons and `cmp lt` to `cmp gt` compare 63-bit fixnums.

### 7.3 Transactions and quotas

Each event runs as a transaction ([vm.md], [scheduler.md]): `actor send`, `post`, `create` and `become` collect their effects, `end commit` applies them and `end abort` discards them. Quotas are charged as [core.rs] charges them: at least one cycle per instruction, the memory of each allocated quad, and one event each time an event is dispatched to its target. A depleted quota sets the sponsor's signal (`E_CPU_LIM`, `E_MEM_LIM`, `E_MSG_LIM`) and suspends the event ([sponsor.md]). The error codes are those of [lib.rs], from `E_OK` 0 to `E_ABORT` −16.

### 7.4 Aborts

[core.rs] reports each aborted transaction through its audit callback, with the reason. The emulator does the same through `set_audit_fn`; the command-line tool prints the report of §10.3.

### 7.5 Decoded instructions

Because ROM is sealed, the interpreter may keep, for each ROM quad, the instruction decoded once: group, operation, operand and successor. The cache is a `Vec` parallel to ROM, filled on first execution and cleared for a range when its file is unloaded (§8.2). It is an optimization and not part of the semantics, and the configuration can switch it off; the instruction tests run both ways. It is also where the JIT compiler attaches native code (§7.6, addendum §11.1). Writing or clearing a range of ROM drops its entries.

### 7.6 Native code

On AArch64 a JIT compiler translates hot code. It exists because most instructions of a uFork program only move values on the stack, a linked list in RAM: `pick`, `roll`, `drop`, `push` and `dup` were 69 % of the first three million instructions of a compile. It changes nothing that a program or its host can observe but the time, the addresses of RAM quads, and when garbage is collected.

**When.** The machine counts how often an instruction is reached as an entry point: after a `jump` or an `if`, at the start of a behavior, after an instruction that native code leaves to the interpreter, or by a `next` that goes back. At the threshold, 16, it has the unit compiled that starts there and stores its address in the cache entry. Native code never runs while a trace function is set. While one continuation is runnable and no event waits, the scheduler has no choice to make, and native code runs on from unit to unit; otherwise it runs ahead (below).

**Units.** A unit is a tree of paths from its entry point. A path follows `next`, both branches of an `if`, and a `jump` to an address that the unit itself pushed; it ends after 64 instructions, at a quad that it already has, at the end of the file's ROM range, or before `actor`, `sponsor`, `end`, `dict` and `deque`, which the interpreter always executes. A unit starts no more than about 64 instructions, or fewer if its code would exceed the reach of a branch. From the end of a path the code goes on to the next unit through the cache table, so that nothing but the table refers to a unit.

**Stack model.** Along a path the compiler keeps a model of the stack: each item is a constant, in a register, or still in its quad. Moving items changes only the model. At the end of the path the stack is written back: no instruction gives a program access to a stack quad itself, so quads whose values are gone are reused and relinked, and most paths allocate nothing.

**All or nothing.** Until its end, a path changes nothing that can be observed. There it checks that the step budget, the cycles and the memory quota suffice for all of its instructions, charges them, one cycle each and every quad that the interpreter would have allocated, and writes the stack. When a check fails, or an operand is something that native code does not handle, such as a list where a number is needed, the code *retreats*: it returns with the state as it was at the entry of the unit, and the interpreter executes the path, with its error if there is one. So errors, aborts and signals have a single implementation. Native code says which instruction made it retreat; one that did so 200 times is left to the interpreter for good, and the units around it are compiled again without it.

**Running ahead.** With several runnable continuations, the scheduler executes one instruction of each in turn, and entering native code for a single instruction would gain nothing. The instructions that native code executes touch only what belongs to their own handler: its stack, its message and state, and constants. Nobody else can see when they happen, only what they cost. So at its turn, a handler executes up to 64 instructions at once (`Config::jit_lead`; 0 switches this off), and the machine remembers how many it is ahead: its *lead*. Its next turns execute nothing. Each charges one instruction, a cycle and the memory that the interpreter would have charged, after the same check of the sponsor's signal, and counts one step. Messages, new actors, `sponsor` and the end of the transaction stay with the interpreter, which reaches them at their own turn. So quotas, signals, messages, timers and errors fall on the same step as without native code.

- *No way back is needed.* When a turn finds that the quota does not suffice or the sponsor is stopped, the transaction is aborted or suspended as the interpreter does it. An aborted transaction leaves nothing behind but garbage, and so does what was done ahead.
- *Costs.* The compiler writes the memory charge of each instruction of a path into a table. Native code that runs ahead leaves at the end of every path and stores the position of the path's row in `NativeState`; a lead holds up to 8 paths.
- *Leads* are in a ring in host memory, in the order of the continuation queue, one entry of 64 bytes for each runnable continuation, and only when a JIT compiler is active. Programs and the collector know the layout of the quads, so nothing is added to them.
- *Many turns at once.* While no event waits, the turns of handlers that are ahead are taken in a loop over the ring alone; at its end the queue in RAM is cut once at its new head.
- *Values that may change.* `quad` with a negative index may read any quad in RAM, such as the quota of a sponsor, which another handler's turn changes. Native code reads only pairs, dictionaries and quads of a program's own types, which never change, and leaves the others to the interpreter.
- *What a host sees.* When the run loop returns at a step limit, the stack and the instruction pointer of a continuation may be up to its lead further than its step. `Machine::ahead` tells by how many instructions. Everything else is exact.

**State.** `NativeState` in `core/native.hpp` is what native code reads at entry and writes at return, at fixed offsets. While it runs, the bases of RAM and ROM, the quotas, the stack pointer and the free list are in callee-saved registers; `x18` is never used, because macOS reserves it. A unit makes sure at its start that the free list has the quads that it may take, through the one function of the machine that native code calls, and reads the base of RAM again, because RAM may have moved.

**Bounds.** Native code follows no word that it has not checked: a stack link must point to a pair within RAM, the next free quad to a quad of the type `#free_t` within RAM, and any other pointer into RAM or ROM. The machine alone never makes a wrong link, but a program can: `quad` makes a sponsor with any quota, and `sponsor cycles` writes a number into that quota. On a bad link the path retreats, and the interpreter gives the result.

**Memory for code.** One region of 32 MiB, never writable and executable at once for a thread: on Linux `mmap` and `mprotect`, on macOS `MAP_JIT` and `pthread_jit_write_protect_np`; then `__builtin___clear_cache`. When it is full, all native code is dropped and compiled anew. The same happens whenever ROM changes, which is only when files are loaded or unloaded, since units may rest on constants of other files.

**Cache.** Every run of the toolchain compiles the same units again. With `--jit-cache DIR` (§10.2) native code is kept in a file between runs. It needs no relocation: units branch only relative to themselves and to the shared code at the start of the region, and find everything else through `NativeState`. So the file holds the used part of the region as it is, the entries of the cache table, with the instructions that native code leaves to the interpreter, and the table of costs.

- *Loading.* The machine asks for a file once, at its first entry point, before it compiles anything; the loader is then done with everything that the program needs at its start. The file is taken over completely or not at all. After that, cached units run at once, without becoming hot first.
- *Validity.* The file contains the ROM and the ranges of the loaded files, which are compared completely; a hash of them only names the file. It also names the build of the emulator, by the id that the linker makes from its content (`LC_UUID` on macOS, the GNU build id on Linux), and the limit of native code. A checksum over the whole file finds damage. Whatever does not fit is a miss, and the run writes a new file.
- *Trust.* Native code from a file runs on the host, outside the machine, and a checksum says nothing about intentions. So the directory and the file must belong to the user, and their modes must let nobody else write; the file must be a regular one with a single link, reached without a symbolic link in the directory; and the directory must neither lie within a directory of `--fs` nor hold one, or a program could write native code for the next run. That is found out by walking up from each directory and comparing the directories themselves, so links and spellings do not matter. An earlier run, without the cache, may still have had the directory within reach; therefore the file-system device never opens or creates a file named `furca-*.jit*`. On macOS an access control list that allows anything is refused too; on Linux the group bits of the mode cover such lists. When a condition fails, the program runs without the cache, and `--stats` says why.
- *Writing.* At its end a run writes a file if there was none, or if the code grew by at least a sixteenth: a warm run still compiles a few dozen units, and not each run should write. It writes a temporary file and renames it. It does not write after native code was dropped, because ROM changed or the region was full, or when the code takes more than three quarters of the region. Then it deletes the files used least recently beyond 16.

A cache helps short runs. On an Apple M3 Pro, in the release build, CPU seconds of the emulator on 2026-12-25, medians of 15 runs in turns for the first three tasks and of three runs for the others, while the desktop was in use:

| Task | Without a cache | Cold cache | Warm cache | Less with a warm cache |
|---|---|---|---|---|
| compile `text.furca` | 0.182 | 0.186 | 0.118 | 35 % |
| compile `token.furca` | 0.194 | 0.195 | 0.143 | 26 % |
| compile `resolve.furca` | 1.511 | 1.508 | 1.397 | 7.5 % |
| link the linker | 3.863 | 3.854 | 3.840 | 1 % |
| run `actors` | 0.263 | 0.256 | 0.255 | within the noise |
| run `fib_actor` | 0.803 | 0.801 | 0.804 | none |

The checksum takes 0.9 ms for 20 MiB.

**Speed.** `emu/tools/bench.sh` compiles three modules of the toolchain, links the linker, and runs two programs of `emu/tools/bench` whose actors work at the same time: `actors`, eight actors that compute, and `fib_actor`, the Fibonacci number of 26 with an actor for each call. On an Apple M3 Pro, in the release build, on 2026-12-24:

| Task | Instructions | Interpreter | JIT compiler | Faster | Native instructions | Native code |
|---|---|---|---|---|---|---|
| compile `text.furca` | 36 million | 1.22 s | 0.20 s | 6.1 × | 97.7 % | 5.3 MB |
| compile `token.furca` | 68 million | 2.21 s | 0.21 s | 10.5 × | 98.8 % | 3.9 MB |
| compile `resolve.furca` | 619 million | 20.1 s | 1.41 s | 14.2 × | 99.3 % | 11.8 MB |
| link the linker | 2518 million | 104.6 s | 3.70 s | 28.3 × | 99.4 % | 2.3 MB |
| run `actors` | 14 million | 2.34 s | 0.25 s | 9.4 × | 100.0 % | 1 KB |
| run `fib_actor` | 20 million | 1.14 s | 0.69 s | 1.7 × | 88.2 % | 4 KB |

Without running ahead, the last two take 2.48 s and 1.31 s with the JIT compiler, longer than with the interpreter, because no instruction of theirs runs natively. `fib_actor` gains less because its handlers are short, mostly 8 to 31 instructions, and about a quarter of its time was in the garbage collector in a profile taken before running ahead.

A Raspberry Pi has not been measured yet; until then the default is `--jit off` (J10). Threshold and unit size were chosen with the same benchmark, before native code checked stack links and free quads (*Bounds*), which costs 4 to 6 %:

| Threshold | Instructions per unit | `text` | `token` | `resolve` | link | Native code for `resolve` |
|---|---|---|---|---|---|---|
| 64 | 192 | 0.24 s | 0.28 s | 1.50 s | 3.75 s | 10.4 MB |
| 256 | 192 | 0.31 s | 0.35 s | 1.77 s | 3.82 s | 6.2 MB |
| 16 | 192 | 0.22 s | 0.23 s | 1.43 s | 3.75 s | 14.3 MB |
| 64 | 400 | 0.26 s | 0.29 s | 1.54 s | 3.80 s | 15.2 MB |
| 64 | 64 | 0.23 s | 0.25 s | 1.46 s | 3.76 s | 5.5 MB |
| **16** | **64** | 0.20 s | 0.21 s | 1.37 s | 3.75 s | 7.4 MB |
| 8 | 64 | 0.20 s | 0.21 s | 1.35 s | 3.74 s | 7.9 MB |
| 16 | 32 | 0.19 s | 0.21 s | 1.42 s | 4.17 s | 5.5 MB |

## 8. Garbage collection and unloading

### 8.1 Collector

The collector is a non-moving, stop-the-world mark and sweep, like [core.rs]'s, run only between instructions: after a commit or an abort, every 256 instructions of a long transaction, and before the run loop returns, each time only when the free list is below a threshold (default an eighth of RAM). After a collection that left too little free, the next waits until RAM has grown by another eighth; within an eighth of the maximum of RAM, it waits until half of the quads that the last collection left are used, or until the quads that 256 instructions may allocate are all that is left. A large live heap near the maximum is therefore not marked at every check. Between instructions the running continuation, with its stack and its event, is in the continuation queue, so the roots below hold everything that a transaction still needs. The roots are those of [vm.md]: the reserved RAM, which holds the queues, the device actors and the root sponsor, the `STUB_T` chain, and the words that devices hold for the host, such as pending timer events and blob proxies. Sweeping links the unmarked quads into the free list of the memory descriptor; devices learn of their dropped proxies as [core.rs]'s `drop_proxy` tells them.

Inside an instruction, an allocation that finds no free quad grows RAM instead of collecting, so that no instruction ever sees a collection half done; [core.rs] collects there and marks it as unresolved. A transaction that runs long, such as a hash over a megabyte, makes garbage faster than RAM can grow; it is collected at its next check. Native code (§7.6) reaches a check only at the end of a path, at most 64 instructions late, and the quads kept back near the maximum of RAM cover these. Handlers that run ahead (§7.6) use quads before their turn; RAM may exceed its maximum by these, at most by an eighth, so that a program that fits without native code fits with it. At that limit no handler runs ahead. RAM that reaches its maximum gives `E_NO_MEM`, which goes into the sponsor's signal as the recoverable errors do (`report_error` in [core.rs]); for the root sponsor, the run loop returns it to the host.

[gc.md] describes an incremental collector but is marked as out of date; the emulator does not need incremental collection: most transactions are short, and a long one is collected between its instructions.

### 8.2 Unloading

While it marks, the collector looks up each ROM pointer that it finds in RAM in the load map (a sorted list of ranges, by binary search) and marks the file. The collector belongs to the machine and knows only the ranges, which the loader gives it whenever the load map changes; after the sweep it calls the loader, which unloads. After the sweep, a file that is unmarked, that no loaded file needs (`DT_NEEDED`), and whose program has no actor left, is unloaded as addendum §10.2 says: removed from the load map, the module map, the symbol map and the build ids; its decoded instructions dropped (§7.5); its ROM range freed. Its tag blocks and the atoms that it caused stay. Unloading repeats until no file is left to unload, so a library that only an unloaded program needed goes in the same collection, after that program. A file that is loaded again gets its tag blocks back, by name and size.

Static images are never unloaded: they own ROM.

## 9. Devices

### 9.1 Model

A device is an actor whose code is the fixnum of its key, as in [core.rs]; an event to it calls the device's handler instead of running code:

```cpp
class Device {
public:
    virtual ~Device() = default;
    Device(const Device&) = delete;                 // C.67: no slicing copies
    Device& operator=(const Device&) = delete;

    [[nodiscard]] virtual Status handle_event(DeviceContext& ctx, EventRef event) = 0;
    virtual void drop_proxy(DeviceContext& /*ctx*/, Word /*proxy*/) {}
    [[nodiscard]] virtual std::optional<Wakeup> pending() const { return std::nullopt; }  // host work

protected:
    Device() = default;
};
```

A handler answers at once by sending messages through `DeviceContext`, or records host work. The run loop collects finished host work with `pending` and turns it into events (§7.1). In deterministic mode (§10.2), the clock is virtual: it advances by 1 µs per instruction, and the run loop jumps it to the next timer deadline when the machine is idle. The I/O device then reads standard input completely before the run, because the timing of input would otherwise change the order of events, and the random device uses the seed. So a run is reproducible.

[io_dev.md] does not say what a read gets at the end of the input, and the reference devices never answer it. The emulator does the same, but then stops waiting for standard input, so that the run loop can become idle. While a read waits for input, the device asks to be polled every millisecond.

### 9.2 Core devices

| Key | Device | Behavior | Specification |
|---|---|---|---|
| 0 | debug | prints each message on standard error, decoded: fixnums, atoms by name, lists, actors and capabilities by address | `debug_key` in [dev.asm] |
| 1 | clock | microseconds since the start of the run, monotonic, as a fixnum; virtual in deterministic mode | [clock_dev.md] |
| 2 | timer | the delayed-message request and the requestor interface with cancellation | [timer_dev.md] |
| 3 | I/O | the requestor for reading and writing code points on standard input and output | [io_dev.md] |
| 4 | blob | byte arrays on the host, handed out as proxies and released through `drop_proxy` | [blob_dev.md] |
| 5 | random | the host's secure random source; a seeded generator in deterministic mode | [random_dev.md] |

With `--fs` (§10.2), the emulator also installs the host device at key 11 ([host_dev.md]), reduced to routing: it serves dynamic devices that the emulator provides, and does not offer the protocol by which programs install their own. A program reaches a dynamic device, and every object that the device makes, through proxies of the host device; each proxy's handle names the dynamic device and the object. A request to a proxy whose handle names nothing fails, and the object goes when the collector drops its last proxy.

| Key | Device | Behavior | Specification |
|---|---|---|---|
| 103 | file system | a requestor: `fs_meta,path` gives a dictionary with `fs_size` or `#?`; `fs_file,path,create` gives a file, a host proxy. A file reads a size into a blob (`#nil` at the end), writes a blob, truncates at its cursor on `#nil`, and seeks on `fs_begin,offset`, answering `#t` inside the file and `#f` when clamped | [fs_dev.md] |

Paths and data are blobs of the blob device, so a program that uses the file-system device lists the blob device too. A path is UTF-8 and is resolved against the first `--fs` directory; an absolute path must lie inside one of them. The device walks the path one component at a time with `openat` and `O_NOFOLLOW`, so neither `..` past the root nor a symbolic link leaves the directories. Every request completes within its event, so a file is never busy. A read allocates no more than the file has left, and fails when the blob device's cap could not hold the blob. A file is closed when its last proxy is collected. Seeking from `fs_cursor` and `fs_end` is not offered.

### 9.3 Granting devices

The boot message of a program is a dictionary from device key to capability. It holds the devices that the program's `NT_FURCA_DEVICES` lists (P1), and loading fails if one of them is not installed (base §7.3). `--grant-all` gives every installed device instead, for images from toolchains that write no device note. A dynamic device counts as installed when the host device serves it, and its entry is a proxy of the host device.

## 10. Host interface

### 10.1 Commands

| Command | Effect |
|---|---|
| `furca-emu run FILE` | boots a static image, or, for a dynamic program, enters operating-system mode, loads it with its libraries and starts it |
| `furca-emu os FILE...` | operating-system mode with several programs, started in the order given |
| `furca-emu info FILE` | prints the header, the segments, the notes, and for shared objects the dynamic section, the modules, the needed modules and the dynamic symbols |

### 10.2 Options

| Option | Default | Meaning |
|---|---|---|
| `--lib-path DIR` | none | directories searched for libraries (§6.1), repeatable |
| `--fs DIR` | none | the directories that the file-system device may use (§9.2), repeatable; without it neither the host device nor the file-system device is installed, and a directory that does not exist is a usage error |
| `--rom-max N`, `--ram-max N`, `--ram-init N` | 2^20, 2^22, 2^16 | memory sizes in quads (§4) |
| `--quota MEMORY,EVENTS,CYCLES` | 2^20, 2^16, 2^24 | the root sponsor's quotas |
| `--refill always\|never` | `always` | the root sponsor's policy (§7.1) |
| `--max-steps N` | unlimited | stop after N iterations of the run loop |
| `--deterministic`, `--seed N` | off, 0 | virtual clock and seeded random device (§9.1) |
| `--grant-all` | off | §9.3 |
| `--trace` | off | prints each instruction with its address, its disassembly and the top of the stack |
| `--jit auto\|on\|off` | `off` | whether to run hot code as native code (§7.6): `auto` where the host supports it, `on` demands it, `off` uses the interpreter alone. `on` is a usage error on a host without a JIT compiler or executable memory, and together with `--trace`, which needs the interpreter |
| `--jit-cache DIR` | none | keeps native code in DIR between runs (§7.6, *Cache*). DIR must exist, and `--jit` must be `on` or `auto`; anything else is a usage error. **The files in DIR are code that runs on the host**, so DIR must belong to the user, be writable by nobody else, and be apart from every `--fs` directory; otherwise the program runs without the cache. `furca-compile` opens the deepest directory that holds its inputs and outputs to the compiler, so DIR must be outside of that. It takes up to 16 files of 10 to 25 MB for programs of the size of the toolchain, and can be deleted at any time |
| `--stats` | off | after the run, prints the steps of the run loop, the instructions executed and the garbage collections on standard error; with the JIT compiler also a line `P native instructions, U units compiled, B bytes of native code`, and with `--jit-cache` a line `L units loaded from the cache, W bytes written to it`, or `cache not used: ` and the reason |
| `--fail-on-abort` | off | an aborted transaction makes the exit status 4 |

### 10.3 Reports

An abort report names the reason and, if it is the pair `kind,site` of a generated abort (base §8.7), the kind by its atom name and the site by its file and nearest symbol:

```text
abort: #pattern at ^1006 (examples.hello + 0x0c0, in examples.hello::boot + 0x0c0)
```

The file comes from the load map, the symbol from `.symtab` if the file has one and from `.dynsym` otherwise. Without a symbol the report gives the address alone. This needs no DWARF: mapping the site to a source line is the debugger's work.

The exit status is 0 when the machine became idle, 1 for a load error, 2 for an error signal of the root sponsor, which is printed with its name from [lib.rs], 3 when `--max-steps` was reached, 4 for an abort under `--fail-on-abort`, and 64 (`EX_USAGE` of `sysexits.h`) for a command line that the tool cannot use, which it explains on standard error.

## 11. Testing

### 11.1 Unit tests

Each instruction is tested in `ufork_core` with Catch2 and `ctest`, on quads written by a small builder in C++, which also serves the tests of the scheduler, the sponsors and the collector. The tests of the arithmetic cover the edges of the 63-bit range, and compare shifts and rotations against a direct port of `bitsr` for counts up to 130.

The JIT compiler (§7.6) has tests of its own, whose encoder expects the words of the LLVM assembler, and runs the others again: `ctest` registers the tests of the core, the loader, the devices and the tool a second time with `FURCA_JIT=1`, when every entry point is compiled at its first execution and an instruction that cannot be encoded aborts the test. Three tests plant bad links in the stack, in the free list and in the continuation queue (§7.6, *Bounds*). The tests of running ahead compare each turn with the interpreter: with every step limit and every small quota, several sponsors, timers, errors, changes of ROM and little RAM. AddressSanitizer does not see into generated code.

The cache of native code is tested with a second machine that takes over the code of the first, also for the generated programs, and with files: cut off at every length, with every byte changed, for another ROM, range, build or limit under the same name, with modes, links and directories that must not be trusted, and written by several runs at the same time.

### 11.2 Files

`ufork_elf` has a writer for the files of the base format and addendum A, used only by tests until the linker exists. Golden tests write the examples of the specifications and check the documented bytes and values:

- the 64-bit image of base §10.4: 45 quads, the segment at 0xc0, `e_entry` 0x200, and the entry quad and q6 as base §10.4 gives them. Run, it sends `#hello` to the debug device; built with a device note that lacks the debug device, it gets no debug capability and aborts with `#pattern` at `^0017`;
- the dynamic program of addendum §12: `.relr.dyn` 0x18 and 0x0000811101991111, the two `R_UFORK_VALUE64` relocations, and the quads after loading at `^1000`.

The loader is tested against files broken on purpose: each check of §5 and §6.3 has a file that fails it.

### 11.3 Conformance

uFork's assembly modules export `test` entry points that report a verdict to a judge capability ([testing.md]). Once the build tool can convert uFork IR into objects (base §5.8) and link 64-bit test images (base §6), the emulator runs these tests; the tests that depend on the width of fixnums, such as overflow at 2^30, are listed and expected to differ. Until then, the unit tests port the cases of uFork's Rust tests (`cargo test --lib` in `vm/rs`) to C++.

### 11.4 Fuzzing

libFuzzer targets, built by the `fuzz` preset with AddressSanitizer and UndefinedBehaviorSanitizer: the loader, which must reject any byte string without crashing or undefined behaviour, and the interpreter, which must run any ROM of valid words without either and stop within its quotas.

- `load_fuzz` loads its input as a static image and as a dynamic program, with a library that `DT_NEEDED` may name, runs what loads, and loads the program again after the collection, so that unloading is fuzzed too. `make_seeds` writes the files of §11.2 as its seed corpus.
- `run_fuzz` builds a ROM of up to 64 quads from its input, mostly instructions whose words are fixnums, reserved quads and pointers into the ROM, and runs an actor at its first quad under small quotas, with and without the decoded-instruction cache.

- `jit_fuzz` generates programs that mostly do not fail, with one to nine handlers under one or two sponsors, and runs each in two machines, one with the JIT compiler and one without. Output, audits, signals, steps and instructions must be equal, and so must everything that the reserved RAM reaches, up to addresses and to the stacks of handlers that are ahead. A quarter of its inputs runs once more with the native code of the first run.
- `cache_fuzz` changes the header and the tables of a file of native code, corrects the checksum, and lets a machine load it, with a compiler that never executes native code.

CI runs each target for a minute on every change.

## 12. Phases

| Phase | Content | Done when |
|---|---|---|
| 1 | the CMake project and CI of §3.1, `ufork_word`, `ufork_elf` reading and writing static images, `ufork_core` with interpreter, scheduler, sponsors and a collector, the debug device, `run` and `info` | the image of base §10.4 sends `#hello` and reports its abort as §10.3 shows, on x86-64 and on a Raspberry Pi |
| 2 | clock, timer, I/O, random and blob devices; deterministic mode; all options | a program that echoes its input and one that waits on a timer run the same in two deterministic runs |
| 3 | the dynamic loader: libraries, modules, symbols, atoms, tag blocks, RELR; `os` | the program of addendum §12 runs, and a program that uses a protocol of a library gets the tags that the library placed |
| 4 | unloading through the collector | a library is unloaded after the last actor that used it is collected, and loading it again gives it a new base |
| 5 | conformance through converted uFork tests, fuzzing, the decoded-instruction cache | the uFork tests pass except the listed width-dependent ones; fuzzing runs clean for 24 hours |

## 13. Decisions

The proposals of draft 0.2 were decided on 2026-12-20, all but P4 as proposed; the sections above follow the decisions. P2 is now part of the base format (base §4.1, draft 1.3).

| # | Question | Decision | Where |
|---|---|---|---|
| P1 | Device grant | Only the devices of `NT_FURCA_DEVICES`, with `--grant-all` for other toolchains | §9.3 |
| P2 | RAM and capability words | `0x4…` and `0x6…` with 60-bit offsets, as §4.1; defined in base §4.1, so that a debugger reads RAM the same way | §4.1 |
| P3 | When to collect | Only between instructions: after a transaction, and every 256 instructions of a long one (amended 2026-12-22, when the linker's SHA-256 ran out of RAM inside one transaction); RAM grows inside an instruction | §8.1 |
| P5 | Project | The six CMake targets of §3.2 in `emu/` of the Furca repository | §3.2 |
| P6 | Defaults | The memory sizes and quotas of §10.2 | §10.2 |
| P7 | Static images | Only machine 3, `Os`, in the target note of a 64-bit image | §5 |
| P8 | Language level | C++23 within what GCC 12 and Clang 16 implement, so that the compilers of current Raspberry Pi OS and Debian releases build it. CI builds with both; a build on a Raspberry Pi is still to be done | §3.1 |
| P9 | Dependencies | None at run time; Catch2 v3 for tests; own ELF reader and option parser | §3.1, §3.2 |
| P10 | Error handling | Machine errors as values, load errors as `std::expected`, no exceptions for control flow | §3.3 |
| — | Usage errors | Exit status 64, which draft 0.2 left undefined | §10.3 |
| — | Deterministic input | The I/O device reads standard input completely before a deterministic run; a read at the end of the input is never answered | §9.1 |

The JIT compiler (§7.6) was decided with the OpenSpec change `add-emulator-jit`:

| # | Question | Decision | Where |
|---|---|---|---|
| J1 | Encoder | An own one for the forty instruction forms needed; LLVM, AsmJit and sljit break P9 | §7.6 |
| J2 | Kind of compiler | One pass over the quads with a model of the stack; no intermediate representation, no registers across units | §7.6 |
| J3 | Unit of compilation | A tree of paths from an entry point, linked through the cache table | §7.6 |
| J4 | Rare cases | Native code retreats to the start of the path and leaves it to the interpreter | §7.6 |
| J5 | Scheduling | Native code runs on while a single continuation is runnable and no event waits; otherwise handlers run ahead of their turns (amended 2026-12-24, J11) | §7.6 |
| J6 | Shared state | A struct with fixed offsets and callee-saved registers, the same on Linux and macOS | §7.6 |
| J7 | Libraries | `ufork_core` has an interface, `ufork_jit` implements it, the tool connects them | §3.2 |
| J8 | Executable memory | One region, never writable and executable at once, emptied when full | §7.6 |
| J9 | Tests | The existing tests with everything compiled, comparison with the interpreter by generated programs and fuzzing, and the bootstraps of the toolchain | §11.1, §11.4 |
| J10 | Default | `--jit off`, until the tests pass on all hosts and the toolchain runs at least twice as fast on Apple silicon and on a Raspberry Pi | §10.2 |

Native code with several runnable handlers was decided with the OpenSpec change `allow-native-code-with-several-handlers`:

| # | Question | Decision | Where |
|---|---|---|---|
| J11 | Several handlers | A handler executes instructions ahead and is charged for one at each of its turns; the order of turns does not change, and nothing is ever undone | §7.6 |
| J12 | Costs | A table of the memory charge of each instruction of a path, not one charge for the whole path, because other handlers may use up the same quota in between | §7.6 |
| J13 | RAM used ahead | RAM may exceed its maximum by the quads used ahead, up to an eighth of it | §8.1 |
| J14 | Length of a lead | 64 instructions and 8 paths, the best of the measured values | §7.6 |
| J15 | Cache | Off unless `--jit-cache` names a directory; the region is stored as it is, and the complete ROM and the build id decide whether it fits | §7.6 |
| J16 | Trust in the cache | By who can write the files; signing them would protect nothing, because whoever can write them can read the key | §7.6 |

One proposal is still open:

| # | Question | Proposal | Where |
|---|---|---|---|
| P4 | Test verdicts | Test images report their verdicts through a judge device in a reserved slot (keys 6 to 10 of [core.rs] are unused), so that the emulator can set its exit status; base §6 leaves the harness open | §11.3 |
