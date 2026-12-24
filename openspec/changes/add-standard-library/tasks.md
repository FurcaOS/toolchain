Each group is a chunk of at most ten minutes of work, without the time of long test runs. Groups 1 to 9 lead to the gate in group 10; the groups after it depend on its result.

## 1. uFork's sources

- [x] 1.1 Copy the 31 modules of uFork's `lib/`, `lib/rq/` and `lib/testing/` at commit `9401339f` to `std/ufork/`, with the license and the commit
- [x] 1.2 Write the script that compares the copy with a checkout
- [x] 1.3 Write `std/ufork/exports.txt` with every export and, for now, no wrapper

## 2. Calls of procedures (D3)

- [x] 2.1 Lower a call of an import with a src string and a function type to a direct entry
- [x] 2.2 Make the adapter when such a name is used as a value or exported as a constant
- [x] 2.3 Golden IR for a call with one, two and no arguments, a value and a constant; check that calls of Furca function values are unchanged

## 3. Operations of the IR

- [x] 3.1 Add the missing operations `deque`, `sponsor` and `debug` to the IR, its dump, its JSON and the object writer
- [x] 3.2 Check that the optimizer leaves them alone, and test their words against object format §4 and uFork's `ir.md`

## 4. Assembler: tokens and lines (D1)

- [x] 4.1 Tokens: names, quoted names, fixnums with radix, characters, literals, types, strings, comments
- [x] 4.2 The directives, labels, statements and operands
- [x] 4.3 Tests for each production of the grammar in `asm.md`

## 5. Assembler: from statements to IR

- [x] 5.1 Instructions with explicit and implicit continuations, and the pseudo-instructions `call`, `return` and `if_not`
- [x] 5.2 Data statements, custom types and `ref`, with several labels on one statement
- [x] 5.3 The errors of the specification, with tests

## 6. Assembler: objects and command

- [x] 6.1 Resolve relative imports, and write the object with aliases, absolute symbols and the module note
- [x] 6.2 Add the request and the script `compile/furca-assemble`, and build the image in `compile/bootstrap.sh`
- [x] 6.3 Tests of the command: output path, exit statuses, refused module names

## 7. Agreement with uFork's assembler (D9)

- [x] 7.1 Let the assembler write the quads of a module as plain text on request
- [x] 7.2 Write the Node script that makes the same text with uFork's `assemble.js`; store the texts for the 31 modules
- [x] 7.3 Compare all 31 modules, and fix the differences

## 8. Linker (D2)

- [x] 8.1 Collect modules by URL, with the check of the name and without a hash
- [x] 8.2 Check that names with a function type are instructions
- [x] 8.3 Tests of the scenarios in the specification, also for a dynamic program

## 9. First program

- [x] 9.1 Write `std/build.sh`, at first for the assembly modules only
- [x] 9.2 Compile, link and run a program that calls `len` and `nth` of `list.asm` and creates `fwd_beh` and `label_beh` of `lib.asm`
- [x] 9.3 Run both bootstraps and both test suites, since the compiler and the linker changed

## 10. Gate: uFork's own tests (D8)

- [x] 10.1 Write a Furca program that runs the `test` behavior of a module and reports its verdict, or that there was none
- [x] 10.2 Run it for the 17 modules, with and without the JIT compiler
- [x] 10.3 Find the reason of each failure; list those that lie in the width of the words. Decide: stop and report if these are more than a few, otherwise go on

## 11. Constants, lists and data

- [x] 11.1 `std.dev` and `std.error`
- [x] 11.2 The wrappers in `std.list`, `std.dict` and `std.equal`
- [x] 11.3 `std.deque`, with `pop` and `pull` in Furca; compare them with a list on random operations (Furca cannot call the two of `deque.asm`, whose own test runs too)
- [x] 11.4 Tests for each name

## 12. Actors

- [x] 12.1 `std.actors`, and `std.assembly` for the tuple of a behavior
- [x] 12.2 `std.cell`, `std.serial`, `std.fork` and `std.future`
- [x] 12.3 Tests for each name

## 13. Requestors

- [x] 13.1 `std.requestor`: `bind`, `thru`, `delay`, `unwrap_result`, `canceller`
- [x] 13.2 `race`, `sequence` and `timeout`
- [x] 13.3 Tests in deterministic runs, with success, failure and cancellation

## 14. Blobs, lines and test helpers

- [x] 14.1 `std.blob` and `std.blob_io`
- [x] 14.2 `std.peg`
- [x] 14.3 `std.line` and `std.testing`
- [x] 14.4 Tests for each name

## 15. Lists and results in Furca

- [x] 15.1 `map`, `filter`, `fold`, `any`, `all`, `find`, `append`, `take`, `drop`, `zip` and `range`
- [x] 15.2 `sort`, as a stable merge sort
- [x] 15.3 `std.result`
- [x] 15.4 Tests, with empty lists and lists of 100000 elements

## 16. Text, arithmetic and maps in Furca

- [x] 16.1 `std.text`, from `furca.link.text` and the UTF-8 code of `furca.link.io`
- [x] 16.2 `std.math`
- [x] 16.3 `std.map`, from `furca.link.map`, with a comparison given by the user
- [x] 16.4 Tests, for maps also against a list on random operations

## 17. Completeness and targets

- [x] 17.1 Fill in `exports.txt`, and write the check against the `.export` lists and the interfaces
- [x] 17.2 Build all modules for the four targets and both profiles; list what does not fit `fpga`
- [x] 17.3 Build twice in different directories and compare; count the instructions of `length` through `std` and directly
- [x] 17.4 Join everything in `std/run-tests.sh`

## 18. Documentation

- [x] 18.1 `std/README.md`: building, using, the modules with an example each, and how to update the copy
- [x] 18.2 `docs/dev/grammar.md` §4.1: function types of imports, and behaviors as tuples; `docs/dev/object-format.md` §5.8: the assembler and the path of the object
- [x] 18.3 The README files of `compile/`, `link/` and the repository
- [x] 18.4 `openspec validate --all --strict`

## 19. Final checks and CI

- [x] 19.1 Both bootstraps, all test suites, and a bootstrap without `std/`
- [x] 19.2 Add `std/build.sh` and `std/run-tests.sh` to `.github/workflows/compiler.yml`
- [ ] 19.3 Push the branch, after approval, and see the workflows pass on Linux and macOS
