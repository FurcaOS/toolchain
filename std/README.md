# The standard library

The modules `std.*` of Furca. Some are written in Furca, such as `std.text` and `std.map`. The others are wrappers: they give the assembly modules of [uFork](https://ufork.org)'s library, `https://ufork.org/lib/`, names and types of Furca. An unchanged copy of the assembly modules is in [`ufork/`](ufork/README.md), so nothing is fetched from the network.

## Building

You need the release build of `furca-emu` (`emu/`), then the images that `link/bootstrap.sh` and `compile/bootstrap.sh` build: the linker, the compiler and the assembler.

```sh
std/build.sh                                  # for os, with debug information
std/build.sh --target rust --profile release  # for another target and profile
```

The objects go to `std/build/TARGET-PROFILE/`, or to the directory that `--output` names. Only what changed is built again. The comment at the top of `build.sh` lists the variables that name other tools.

An assembly module with a number that does not fit the target is named and left out. That concerns only `fpga`, with its 15-bit fixnums, and there `dev.asm` and `hum.asm`; no wrapper needs them.

## Using it

```furca
// hello.furca
import { io_key } from std.dev
import { map } from std.list
import { decimal, join } from std.text

boot(caps) {
    let io is Requestor<Fixnum?, Fixnum?> = caps[io_key]
    let squares = map([1, 2, 3], fn (n) => decimal(n * n))
    for c in join(squares, ", ") { await io(c) }
    await io('\n')
}
```

The compiler finds the library with `-I`, the linker with `search`. The file `hello.request` holds the request for the linker:

```text
output hello.elf
kind image
target os
root hello
search .
search std/build/os-debug
devices 3
```

```sh
compile/furca-compile hello.furca --target os -I std/build/os-debug
link/furca-link hello.request
emu/build/release/furca-emu run hello.elf    # prints 1, 4, 9
```

The image holds only what the program uses. A call through a wrapper takes a few instructions more than one of the assembly procedure: `length` takes 6, for a list of any length.

## Modules

The example of each module stands in a handler or in `boot`, with the names imported from the module. The comments in the modules describe every function, and the programs in `tests/` use every one of them.

| Module | Written in | Content | Example |
|---|---|---|---|
| `std.actors` | assembly | small actors that pass messages on | `let f = create forward(target)` |
| `std.assembly` | Furca | the behavior of code in an assembly module | `let b: Behavior<Actor> = behavior(fwd_beh, target)` |
| `std.blob` | assembly | bytes outside the memory of the program | `let part = create slice(2, 3, blob)` |
| `std.blob_io` | assembly | streams from and to blobs | `let read = create reader()` |
| `std.cell` | assembly | a value that several actors share | `let c = create cell(5)` |
| `std.deque` | both | queues with two ends | `let (rest, first) = pop(put(queue, 2))` |
| `std.dev` | Furca | the keys of the devices | `let blobs is Actor = caps[blob_key]` |
| `std.dict` | assembly | operations on dicts | `let ages = set(["Ada": 36], "Ada", 37)` |
| `std.equal` | assembly | equality of contents | `let same = deep_equal([1, 2], [1, 2])` |
| `std.error` | assembly | the error codes of the machine | `let out_of_memory = E_MEM_LIM` |
| `std.fixed` | Furca | numbers with four decimal places | `let total = 12.99 * whole(count)` |
| `std.fork` | assembly | two services at the same time | `let two = create both(service, service)` |
| `std.future` | assembly | a value that is set once | `let later = create future()` |
| `std.line` | assembly | lines from and to the I/O device | `let lines = create line_writer(io)` |
| `std.list` | both | functions on lists | `let sorted = sort([3, 1, 2], fn (a, b) => a < b)` |
| `std.map` | Furca | ordered maps, balanced trees | `let m = insert(numbers, "one", 1)` |
| `std.math` | Furca | arithmetic | `let n = clamp(120, 0, 100)` |
| `std.peg` | assembly | patterns that match the bytes of blobs | `let digit = create pred_in([digit_range])` |
| `std.requestor` | assembly | requestors made of others | `let quick = create timeout(requestor, 100, timer)` |
| `std.result` | Furca | a value, or an error | `let value = value_or(result, 0)` |
| `std.serial` | assembly | one request at a time | `let one_by_one = create serializer(service)` |
| `std.testing` | assembly | actors for tests | `let judge = create referee(verdict, timer, 100, [1, 2])` |
| `std.text` | Furca | functions on texts, and UTF-8 | `let parts = split("a,b,,c", ',')` |

What to know when using them:

- **Behaviors.** A wrapper of a behavior is a function whose result goes to `create` or `become`. When a type occurs only in the result, name it first: `let pausing: Behavior<Requestor<Any, Any>> = delay(10, timer)`, then `create pausing`.
- **Equality.** `==` compares lists, tuples and texts by identity, and records and enums too, unless they have a method `equals`. Use `equal` of `std.text` or `deep_equal` of `std.equal` for their contents.
- **Counting.** `nth` of `std.list` counts from 1, as in uFork; `xs[i]` counts from 0.
- **Numbers with a point.** `12.99` has the type `Fixed` of `std.fixed`, without an import. Whole numbers are not converted: write `price * 3.0`, or `price * whole(count)` for a `Fixnum`.
- **Characters on `fpga`.** Characters from U+4000 do not fit its fixnums.

## Assembly modules without a wrapper

Every module of `https://ufork.org/lib/` can be imported by its URL, with a type for each name. The compiler cannot check these types. The linker checks that a constant is a constant and that a function is code.

```furca
import { from_msg_beh } from "https://ufork.org/lib/future.asm"
import { len: fn([Fixnum]) -> Fixnum } from "https://ufork.org/lib/list.asm"
```

[`ufork/exports.txt`](ufork/exports.txt) names the wrapper of each export, or says why it has none. Without a wrapper are:

- `div_mod.asm`: `/` and `%` compute the same with one instruction;
- `timer.asm`: uFork prefers the timer device;
- `hum.asm` and `scm.asm`: the runtimes of other languages.

## Tests

```sh
std/run-tests.sh [NAME...]
```

The script builds the library and checks:

- **names**: every export of uFork has a wrapper or a reason, and every function of the library is used by a test;
- **quads**: `compile/furca-assemble` makes the same quads as uFork's assembler;
- **targets**: everything builds for all targets and profiles, and two builds are the same;
- **pay**: a program pays only for what it uses;
- the programs in `tests/`, among them `ufork_tests`, which runs the 17 tests that uFork's modules have for themselves.

[`ufork/README.md`](ufork/README.md) says how to update the copy of uFork's library.
