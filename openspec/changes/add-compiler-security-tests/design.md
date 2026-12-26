## Context

The compiler is a Furca program that runs in `furca-emu`. This already limits the damage of a hostile source: the compiler's memory accesses are checked, and it reaches only the directories that the wrapper grants. What remains are inputs that keep it running or fill the memory, internal errors, and wrong code.

What exists:
- `compile/tests/errors` and `compile/tests/check` hold cases written by hand;
- `matrix.sh` compares the compiler with stage 0, and `opt_runs.sh` unoptimized with optimized runs, both on a fixed corpus;
- `check_decl` rejects cyclic conformances between actors, `check_const` cyclic constants, and the linker cyclic imports;
- the optimizer verifies the IR that it writes;
- `emu/fuzz` fuzzes the loader, the interpreter, the JIT compiler and its cache, but no Furca source.

Probes with the current compiler on 21 hostile inputs gave the first and the last error of the proposal, four small programs the others. The remaining inputs ended properly, among them 5,000 nested parentheses, 2,000 nested blocks, a number of 100,000 digits, invalid UTF-8, and control and bidirectional characters, which the messages do not repeat. A small module compiles in 0.07 seconds, so that thousands of programs a minute are possible.

The largest source of the repository has 2,677 lines. Probes with larger generated ones, for `os` in the debug profile, needed these numbers of instructions, in millions:

| Shape | Smaller size | Larger size | Growth at 4 times the size |
|---|---|---|---|
| chain of local variables, each used by the next | 250: 296 | 1,000: 4,846 | 16.4 |
| list literal | 1,000: 327 | 4,000: 3,656 | 11.2 |
| cases of an enum | 1,000: 647 | 4,000: 5,665 | 8.8 |
| functions | 1,000: 1,017 | 4,000: 5,102 | 5.0 |
| assignments in one function | 1,000: 325 | 4,000: 1,453 | 4.5 |
| operands of one sum | 1,000: 109 | 4,000: 475 | 4.4 |
| nested parentheses | 5,000: 55 | 20,000: 225 | 4.1 |
| lines of comment | 10,000: 1,499 | 40,000: 6,135 | 4.1 |

The first three grow much faster than the source. The chain of 4,000 variables, 100 KB, did not end within 25 seconds.

## Goals / Non-Goals

**Goals:**
- Find wrong code, crashes and endless compiles without a person writing the case.
- Every finding can be repeated from a seed, and becomes a small regression case.
- Keep the cost of a compile near proportional to the size of the source.
- Show that the checks which the compiler puts into programs work in every kind of build.

**Non-Goals:**
- A proof that the compiler is free of errors.
- Defenses against the host, such as a program that attacks `furca-emu`; `emu/fuzz` covers these.

## Decisions

### D1: The generator computes the expected output

Csmith leaves the expected result open and compares independent compilers. Furca has one compiler. Its builds with and without `--optimize` share the parser, the checker and the lowering, so an error there gives the same wrong output everywhere; string patterns are an example. The generator therefore evaluates each program while it writes it, by the rules of the grammar.

It is written in C++ and uses nothing of the compiler or the emulator, whose arithmetic it repeats from §3.5 and §4.8 of the grammar. A generator in Furca would be compiled by the compiler under test and could make the same mistake.

### D2: What the programs contain

A program is a tree of numbered statements over typed values. It never uses what the grammar leaves open, and all loops have a fixed number of turns. The constructs come in steps, each useful on its own:

1. fixnums with overflow, Euclidean division and shifts; `Bool`; `let`, `var`, `if`, `while`, `for`; functions;
2. records, enums, tuples, lists, dicts, strings, optionals, and `match` with all kinds of patterns;
3. closures, functions as values, operators through methods, overloads, default values, generic functions, protocols with default methods;
4. actors with state, `send`, `become`, `await`, and transactions that abort;
5. a second module that exports what the first uses.

The program sends its results to the debug device. Aborts are part of the expected output: a division by zero drops the sends of its transaction.

Constants are written both as literals and as values that arrive in a message, so that the optimizer computes some operations and the machine others.

### D3: Eight variants

Each program is compiled and linked for `os` with the profiles debug and release, each with and without `--optimize`, and each image runs with `--jit off` and `--jit on`, with `--deterministic`. All outputs must equal the expected one. One in twenty programs is also compiled for `js`, `rust` and `fpga` and twice for `os`, where both objects must be the same.

Stage 0 is no variant: it has errors that the present compiler no longer has.

### D4: Invalid input

Three kinds, all made by the same C++ program from a seed:
- *tokens*: a source of the corpus or a generated program in which tokens are removed, doubled, swapped or replaced, or a part is nested many times;
- *bytes*: changed, cut and random bytes;
- *objects*: a valid module that imports an object with changed bytes, mostly in its interface section.

The compiler must end with status 0 and an object, or with status 1, at least one diagnostic and no file. Status 1 without a diagnostic, any other status, and a file outside the output directory are findings, and so are diagnostics without a position or with control characters.

### D5: Limits in instructions, not seconds

`furca-emu` can end a run after a number of instructions and quads. The tests use this limit, not a clock, so that a slow machine does not report a hang, and a finding is the same everywhere. The limit grows with the size of the input. It is set to ten times what the valid modules of the corpus need for their size.

A trial with `--refill never` and `FURCA_COMPILE_QUOTA` ended the endless compile after 0.7 seconds with `E_MEM_LIM` and status 2. The wrapper uses 2 for usage errors too, so the tests also read the message.

### D6: Findings

`fuzz.sh` names the seed, the variant and the difference. The generator can leave out statements by number and computes the expected output again; the script uses this to make a failing program smaller. For invalid input it removes pieces of the text.

Each finding is fixed in this change. Its small case goes to `compile/fuzz/regress/`, which every run checks first. When a finding is a gap in the grammar, the grammar is made clear and the generator follows it.

The end is measurable: after the last fix, one hour with eight processes and seeds never used before finds nothing.

### D7: Defenses of compiled programs

| Defense in C | Its danger | Counterpart in Furca and uFork | Test |
|---|---|---|---|
| Stack protector | overwritten return address | the stack is a list that no program can address; the machine checks its ends | list index past the end, in constant and computed form |
| Control-flow integrity | jump to other code | a message reaches a handler only by its tag and with arguments of the declared types | messages with wrong tags, too few, too many and wrong arguments, for each kind of type |
| ASLR | guessed addresses | capabilities and functions cannot be made from numbers | numbers, atoms and lists where a capability or function is expected |
| Bounds and overflow checks | silent errors | failed patterns, `assert`, division by zero and wrong `await` replies abort | one program for each |
| Least privilege | too many rights | a program gets only the devices that it names | access to a device that it does not name |

The attackers are assembly modules, because the type checker refuses such messages in Furca. An attack passes when the transaction aborts and nothing of it can be seen: no send, no changed state. Each runs in the eight variants, since an optimizer that removes a check would be the real danger. Memory for native code that is never writable and executable at once is tested in `emu/tests`.

### D8: Fixes known now

- Aliases, default values and conformances of protocols: the checker follows each once and reports a cycle at its first declaration, as rules in §6 of the grammar (D11).
- Imports: the compiler reports the whole cycle (D12).
- Chains of local variables, lists and enums: the cost grows with the square of the size (D10).
- String patterns, protocol methods on type parameters and default methods: corrected to what the grammar says.
- Diagnostics: after 100 errors the compiler prints how many more there are and ends. Lines of more than 200 columns are shown around the error only.

### D9: Where the tests run

`compile/fuzz/fuzz.sh --quick` checks the regression cases, the cycles, the attacks and the growth of each shape of D10 at small sizes, then a fixed list of seeds, in about three minutes with the JIT compiler. It becomes the part `compiler-fuzz` of the compiler workflow, with the files of `compiler` and its images. Fixed seeds keep a run from failing without a change. `--minutes N` searches with new seeds, by hand.

### D10: Huge sources

`compile/fuzz/huge.sh` has the generator write valid sources of one shape and a given size. A shape repeats one thing: declarations (functions, records, cases of an enum, handlers of an actor, constants, imported names), statements and local variables of one function, arms of a `match`, elements of a list and a dict, operands, arguments and parameters, characters of a string, a name and a comment, and levels of nesting of blocks, types, patterns and `else if`. One more shape mixes all of them. The sources avoid what the grammar leaves open, and small programs of each shape also run and must print the computed value.

Two checks:
- *Growth*: each shape is compiled at a size and at twice that size, large enough that the fixed cost of a compile does not hide the growth. The number of instructions may grow by a factor of at most 2.5: 2 is proportional, 4 is the square, and the rest leaves room for sorted tables. Instructions are the same on every machine, so this check also runs in the workflow. The same factor holds for the memory in use after garbage collection.
- *Size*: each shape is compiled at 1 MB, about seven times the largest source of the repository, in both profiles, with and without `--optimize`, within the limits that the wrapper sets by default. The object is linked, so that tables with more entries than any present module has are tested in the linker's reader too. This takes minutes and runs by hand and in the last search.

When a source is too large for a limit of the target, such as the width of a relocation or of a fixnum, the compiler reports an error; an object that is wrong without a message is a finding.

A maximum size of sources was considered and rejected: it would hide the square growth, which hits at 24 KB already, and refuse generated tables that compile well.

### D11: Cycles between declarations

A cycle is an error only where the compiler has to follow it to the end. Probes of the present compiler gave:

| Cycle | Now | Expected |
|---|---|---|
| type aliases: itself, two, in a list, in a function type, generic, growing (`type A<T> = A<[T]>`), never used | runs forever | error, new rule |
| default values of functions and of records that need each other | runs forever | error, new rule |
| conformance of a protocol to itself or in a circle | accepted | error, new rule |
| conformance between actors | error | error (rule 26) |
| constants, also in records | error | error; the message names the cycle |
| functions without a declared return type | error | error (rule 15) |
| initial values of fields | error | error (rule 7) |
| bounds of type parameters | error | error (rule 17) |
| imports | depends on the objects that exist | error (D12) |
| records and enums that contain each other, also generic and growing | compiles | compiles, `==` and `is` included |
| alias to a record that uses the alias in a field | compiles | compiles |
| functions with declared return types that call each other | not probed | compiles |
| actors that take or create each other | compiles | compiles |
| projections and mixins | not supported yet | no endless run; an error once they are supported |

A default value is part of a cycle when filling it in needs itself: `fn f(a: Fixnum = g())` with `fn g(a: Fixnum = f())`. A default value that calls a function whose body calls back is no cycle, because the body runs later.

The cases are written by hand in `compile/tests/errors` and `compile/tests/check`, since there are few kinds. Each error case exists with one, two and three declarations, in both orders, with and without a use, because the probe hung for unused aliases as well. In addition, the changes of D4 get one that replaces a name in a declaration by the name of another declaration of the same kind, which makes cycles that nobody thought of.

### D12: Import cycles

`L -> R` means that L imports R. The compiler reads one source and the objects of the modules that it imports, so it sees a cycle only through objects of earlier compiles. A probe with `a -> c -> b -> a`, where `a` got its import last, gave:

| Step | Now | Expected |
|---|---|---|
| no objects exist, any module of the cycle | error: no `c.o` | the same |
| compile `a`, which closes the cycle | compiles | error with the cycle |
| compile `b` afterwards | "the module 'a' imports itself", at a position in the interface of `b`, and "undeclared type 'A'" | error with the cycle only |
| link objects that form a cycle | error with the cycle | the same |

The compiler already follows the imports in the interfaces of imported modules. When it meets the module that it compiles, or a module on the path that led there, it reports `import cycle: a -> c -> b -> a`, in the linker's words, at the import of its own source that begins the path, and reports nothing else about these modules. For a cycle that does not contain the compiled module, as in `m -> a -> b -> a`, the message names the cycle only.

An object of an earlier compile can show a cycle that the sources no longer have. The message therefore appears only when an interface that is read names the import; compiling the changed module again removes it. The linker stays the last check, because an interface need not name each import.

The tests cover cycles of one to four modules, each with functions, aliases, records, protocols and constants as what is imported, with each module of the cycle compiled last, and a cycle behind a module that is not part of it. A diamond, `a -> b -> d` with `a -> c -> d`, is no cycle and compiles.

## Risks / Trade-offs

- [The number of findings is unknown, and all are to be fixed] → The constructs come in the steps of D2, and each step ends clean before the next begins. If one finding needs a redesign, that is a decision for the owner of the project.
- [The generator misreads the grammar] → A difference is first checked against the grammar; errors of the generator cost time but do no harm.
- [An error in both the generator and the compiler] → They share no code, but the same person may read the grammar wrongly twice.
- [Square growth may lie in a data structure that the whole compiler uses] → Before anything is changed, the instructions are counted per phase and per function, from `furca-emu --trace` of a small source. A shape whose fix needs a redesign is a decision for the owner of the project.
- [Fixes change the objects that the compiler writes] → `compile/bootstrap.sh` reports the difference from stage 0 and looks for the new fixed point.
- [Fixed seeds stop finding errors] → They guard against new ones in later changes; the search with new seeds is a matter of one command.
