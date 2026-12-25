## Context

What was checked on 2026-12-24, with the current compiler and uFork's `main` at commit `9401339febfdf69b2986ebfdc5d13e1f046b4e6a`:

- **Imports.** `import { len: fn([Any]) -> Fixnum } from "https://ufork.org/lib/list.asm"` compiles. The linker stops at such an import, because nobody makes the object (`furca-linker` specification). For its own use `link/` has a copy of the device keys, `ufork.dev`.
- **Procedures.** For `len(xs)` the compiler emits `push list.len; part 1; jump`. It takes the name for a Furca function value, which is a pair of code and captured variables. An assembly label is an instruction, so `part 1` gives `#?` and the call fails. This was read from the IR, not run, since such a program cannot be linked.
- **Convention.** Otherwise the two fit. Furca pushes the arguments from left to right and then the return address, and the callee replaces them by the result. `len` in `list.asm`, `( list -- len )`, starts with `roll -2 ; k list`, which expects exactly that.
- **Behaviors.** A `Behavior<P>` is the pair `code,state`, and `create` takes it apart. A tuple `(fwd_beh, target)` is the same pair, and `is Behavior<Actor>` narrows it. Tuples are improper lists, as assembly states are: `(label_beh, target, label)` gives the state `target,label`. Wrappers of this kind compile today.
- **Language subset.** Events and conformances to `Requestor` and `Service` are not supported by the compiler. Awaiting requestors and services is.
- **The library.** 31 modules with about 6900 lines. uFork's assembler reads all of them without errors under Node. They use 23 of its operations, among them `deque` and `debug`, which the compiler's IR lacks; it also lacks `sponsor`, which the library does not use. 17 modules export a `test` behavior.

## Goals / Non-Goals

**Goals:**

- A program for `os` can use `std` and be linked and run with the tools in this repository alone.
- Wrappers have the types that a Furca programmer expects, and cost at most a few instructions more than the assembly code.
- It is visible which assembly exports are wrapped, and which are not and why.
- uFork's own tests of its library pass in `furca-emu` with 63-bit fixnums, or the differences are listed.

**Non-Goals:**

- Running programs for `js`, `rust` or `fpga` here. The library is built for these targets, but only `os` is run.
- Replacing uFork's assembler for uFork's own users.

## Decisions

### D1: An assembler in Furca

`compile/furca-assemble` parses a module, builds the `IRModule` of the compiler and writes the object with `object_write`, which already knows imports by source string, aliases and the empty interface. The language is small: 40 operators, labels and three directives.

*Alternatives:*
- uFork's `assemble.js` under Node or Deno with a converter of its IR, as object format §5.8 describes. It would add a second runtime to a toolchain that needs none since the Swift compiler was removed. It serves as the reference in tests instead (D9).
- Rewriting the library in Furca. It would not be what was asked for, requestors cannot be written yet, and fixes in uFork would have to be ported.

§5.8 is changed to allow either way.

### D2: Objects of URLs

The object of `https://ufork.org/lib/list.asm` is `https/ufork.org/lib/list.asm.o` in a search directory: `://` becomes `/`, and `.o` is added. A part `..`, an empty part or a character outside letters, digits, `.`, `_`, `-` and `/` is an error, so that a name never leaves the search directory. The assembler gets the URL of the module as an option and resolves relative imports such as `./std.asm` against it; the object contains only full URLs, as in the symbol `https://ufork.org/lib/std.asm::cust_send`.

The linker needs no interface hash for these modules, since they have none.

### D3: Calling procedures

An import item from a source string with a function type names code. The compiler enters it directly, as it does for a function of the same module: arguments, return address, code. When the name is used as a value, for example passed to `map`, the compiler wraps it with the adapter that it also makes for named functions.

The linker checks that the symbol is an instruction, like the check for typed constants. It cannot check the number of arguments or the types; these are taken on trust, as grammar §4.1 says. That is the reason why programs should use the wrappers, where this was checked once.

A `Behavior<P>` as the type of an import item stays accepted but does not work for a label, because a label is not a pair. The grammar says so and shows the tuple.

### D4: The shape of a wrapper

```furca
import { rev as asm_rev: fn(Any) -> Any } from "https://ufork.org/lib/list.asm"

export fn reverse<T>(xs: [T]) -> [T] {
    let r = asm_rev(xs)
    if r is [T] { return r }
    abort #bad_result
}
```

- Procedures become functions. Results of a simple type are declared in the import; generic ones are narrowed with `is`, which looks at the first pair only.
- Behaviors become functions that return a `Behavior<P>`, to be used with `create`: `let r = create race([a, b], undef)`. They are named after the behavior without `_beh`.
- Constants become typed constants, which are aliases and cost nothing.
- Names are written out where assembly abbreviates (`reverse`, `length`), and keywords are avoided.
- Procedures that return two values, `pop` and `pull` of `deque.asm`, cannot have a Furca type. `std.deque` has them in Furca, on the same representation, and returns a tuple.
- Tail sequences such as `cust_send` and `return_value` in `std.asm` are jumped to and never return. They cannot be wrapped and are not needed.

When a type parameter occurs only in the result, the caller writes the type: `let d: Deque<Fixnum> = empty()`.

### D5: Modules

| Module | From | Content |
|---|---|---|
| `std.dev` | Furca | the device keys and request tags of `dev.asm`; the numbers are written again, because `dev.asm` does not fit `fpga`, and a test compares them |
| `std.error` | `std.asm` | the error codes `E_OK` to `E_STOP` |
| `std.list` | `list.asm`, Furca | `length`, `nth`, `reverse`, `reverse_onto`; `map`, `filter`, `fold`, `any`, `all`, `find`, `append`, `take`, `drop`, `zip`, `sort`, `range` |
| `std.dict` | `dict.asm` | `has`, `get`, `add`, `set`, `delete`, `size` |
| `std.deque` | `deque.asm`, Furca | `Deque<T>` and its operations |
| `std.equal` | `eq.asm` | `deep_equal` |
| `std.actors` | `lib.asm` | `sink`, `constant`, `forward`, `once`, `label`, `tag`, `relay`, `tee`, `broadcast`, `race` and the others; the name `std.actor` is not possible, because `actor` is a keyword |
| `std.assembly` | Furca | `behavior`, which makes a behavior from the code of an assembly module and a state |
| `std.cell` | `cell.asm` | a shared mutable value |
| `std.serial` | `serial.asm` | `serializer` for a `Service<A, R>` |
| `std.fork` | `fork.asm` | two services at the same time |
| `std.future` | `future.asm` | a value that is set once |
| `std.blob` | `blob.asm` | `init`, `slice`, `pair` |
| `std.blob_io` | `blob_io.asm` | readers, writers and copying |
| `std.peg` | `blob_peg.asm` | patterns over blobs |
| `std.line` | `line_buffer.asm` | lines from and to the I/O device |
| `std.requestor` | `rq/*.asm` | `bind`, `canceller`, `delay`, `race`, `sequence`, `thru`, `timeout`, `unwrap_result` |
| `std.testing` | `testing/*.asm` | `assert_equal`, `is_equal`, `referee`, mocks |
| `std.text` | Furca | joining, splitting, comparing, numbers and UTF-8 |
| `std.math` | Furca | `min`, `max`, `abs`, `clamp`, `pow`, `gcd` |
| `std.result` | Furca | `Result<T, E>` |
| `std.map` | Furca | a balanced tree with a comparison given when it is made |

Without a wrapper: `div_mod.asm`, because `/` and `%` compute the same with one instruction; `timer.asm`, which uFork itself calls a proof of concept in favour of the timer device; `hum.asm` and `scm.asm`, the runtimes of other languages.

`std.text` and `std.map` start from the code in `link/furca/link/`, which stays where it is. The bootstrap must not depend on a library that needs the bootstrapped compiler.

### D6: A copy with a fixed commit

`std/ufork/` holds the 31 modules unchanged, with uFork's license and a file that names the commit. A script compares them with a checkout of uFork and lists what changed; nothing is fetched in a build. The modules must not be edited here. If one fails with 63-bit fixnums, it is listed and reported to uFork.

*Alternative:* a git submodule would add the whole repository of uFork to every checkout for 200 KB of sources.

### D7: Building

`std/build.sh --target os --profile debug` compiles and assembles into `std/build/os-debug/`, which holds `std/list.o` and `https/ufork.org/lib/list.asm.o`. A program gets this directory with `-I`, and the linker with `search`. The scripts `furca-compile` and `furca-link` do not add it by themselves: their file-system directory is the deepest one that holds all inputs, and it would grow for every program. The build tool will do this later.

Assembly objects have no debug information, also in a debug build. The linker already accepts such objects.

### D8: Order and gate

First the call, the assembler and the linker, up to a program that prints the length of a list through `list.asm`. Then uFork's own tests run (D9). Only then the wrappers are written. If more than a few of uFork's tests fail for reasons that lie in the 63-bit words, the work stops and the result is reported.

### D9: Tests

- **Assembler against uFork's:** both write the quads of a module in the same plain text. The reference texts are made once with Node from the fixed commit and stored, so the tests need no Node.
- **uFork's tests:** a Furca program creates the `test` behavior of each of the 17 modules with itself as the judge and sends it the devices. Each verdict must be `true`.
- **Wrappers:** a test program per module covers every exported name.
- **Completeness:** `std/ufork/exports.txt` names for each assembly export the wrapper, or the reason why there is none. A script compares it with the `.export` lists and with the interfaces of the Furca modules.
- **Targets:** all modules are built for the four targets; a module whose numbers do not fit the 16-bit words of `fpga` is listed. These are `dev.asm`, for an emoji in its demo, and `hum.asm`. Nearly every module of uFork imports `dev.asm` for a demo, so the linker accepts a missing object as long as nothing that the image keeps refers to it.

## Risks / Trade-offs

- [Assembly code depends on 32-bit words] → uFork's tests at the gate (D8).
- [A wrong type in a wrapper breaks programs without a message] → every wrapper has a test, and the linker checks that procedures are instructions.
- [The assembler differs from uFork's in rare syntax] → the reference texts cover what the library uses; tests for each production of the grammar in `asm.md` cover the rest.
- [Changes of the compiler and linker break the bootstrap] → both bootstraps run, and the seed stays as it is, because neither tool uses the new features for itself.
- [uFork changes its library] → fixed commit and the comparison script.
- [Closures and tuples make some wrappers slower than assembly] → a test counts the instructions of `length` through `std` and directly.
- [Names may have to change once events and requestors are supported] → `std` has no stable version yet; the documentation says so.

## Migration Plan

Nothing uses `std` yet. A link that failed because of a URL still fails when no search directory has the object, with a message that names the path. `ufork.dev` stays for the tools.

## Open Questions

- Should the compiler reject `Behavior<P>` as the type of an import from assembly? Scheme and Humus modules might export real pairs, so it is only documented for now.
- Should the wrappers of requestors move to Furca when the compiler supports the conformance? Their names and types are chosen so that this would not break programs.
