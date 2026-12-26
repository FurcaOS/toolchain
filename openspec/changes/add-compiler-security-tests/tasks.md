Each group is a chunk of at most ten minutes of work, without the time of builds and test runs. The groups that fix what a search or a measurement found (10, 12, 14, 16, 18, 19, 20 and 23) are the exception: their size depends on the findings. The work is done on a branch of its own from `main`.

## 1. Known errors: aliases and diagnostics (D8)

- [ ] 1.1 Add the rule on cyclic aliases to §6 of the grammar
- [ ] 1.2 Report cycles in the checker, with error cases for one, two and three aliases, in lists and function types, generic, growing and unused
- [ ] 1.3 Stop after 100 errors and shorten long source lines, with test cases

## 2. Known errors: cycles of default values and protocols (D11)

- [ ] 2.1 Add the rules on default values and on conformances of protocols to §6 of the grammar
- [ ] 2.2 Report cycles of default values of functions and records, with error cases and one valid case with a given argument
- [ ] 2.3 Report cycles of conformances between protocols, with error cases and one valid case with protocols that name each other in handlers

## 3. Tests of cycles in the other declarations (D11)

- [ ] 3.1 Add error cases for constants, inferred return types, fields, bounds of type parameters and actors, each with one, two and three declarations where possible
- [ ] 3.2 Add cases that compile and run: records and enums that contain each other, also generic and growing, with `==` and `is`; an alias inside its own record; functions that call each other; actors that take and create each other
- [ ] 3.3 Add cases for projections and mixins that expect today's message

## 4. Import cycles (D12)

- [ ] 4.1 Report `import cycle: a -> b -> c -> a` in the compiler, at the import of the compiled source, without errors that only follow from it
- [ ] 4.2 Write a test script that builds cycles of one, two, three and four modules, with each module as the one that closes the cycle, and importing functions, aliases, records, protocols and constants
- [ ] 4.3 Add a cycle behind a module outside it, the diamond, which compiles, and a cycle that was removed from the sources and disappears after compiling again
- [ ] 4.4 Add cycles of one, three and four modules to the linker's `collect_test`, which has only one of two

## 5. Known errors: patterns and protocols (D8)

- [ ] 5.1 Make string literals match in patterns, with a program that runs
- [ ] 5.2 Make methods of a protocol work on values of a type parameter
- [ ] 5.3 Make default methods of protocols work for records and enums
- [ ] 5.4 Run `compile/run-tests.sh --slow` and `compile/bootstrap.sh`

## 6. Generator: values and statements (D1, D2 step 1)

- [ ] 6.1 Write `compile/fuzz/generate.cpp` with seeds, the tree of numbered statements and its output as text
- [ ] 6.2 Evaluate fixnums as §4.8 says: 63 bits, Euclidean division, shifts
- [ ] 6.3 Test the evaluation against values from the grammar and from uFork's documents

## 7. Script for programs (D3)

- [ ] 7.1 Write `compile/fuzz/fuzz.sh`: build the generator, compile, link and run the eight variants, several programs at once
- [ ] 7.2 Compare with the expected output, and print seed, variant, difference and the command to repeat it
- [ ] 7.3 Add the sample for the other targets and for equal objects

## 8. Smaller failing programs (D6)

- [ ] 8.1 Let the generator leave out statements by number and compute the output again
- [ ] 8.2 Make failing programs smaller in the script
- [ ] 8.3 Check that the tests find an error put into a copy of the optimizer and one put into a copy of the lowering

## 9. Data and patterns (D2 step 2)

- [ ] 9.1 Generate records, enums, tuples, lists, dicts, strings and optionals
- [ ] 9.2 Generate `match` with all kinds of patterns

## 10. First search

- [ ] 10.1 Search ten minutes with steps 1 and 2
- [ ] 10.2 Fix each finding and add its case to `compile/fuzz/regress/`; repeat until the search finds nothing

## 11. Functions and protocols (D2 step 3)

- [ ] 11.1 Generate closures, functions as values, overloads and default values
- [ ] 11.2 Generate operators through methods, generic functions and protocols with default methods

## 12. Second search

- [ ] 12.1 Search ten minutes with steps 1 to 3
- [ ] 12.2 Fix each finding and add its case; repeat until the search finds nothing

## 13. Actors and modules (D2 steps 4 and 5)

- [ ] 13.1 Generate actors with state, `send`, `become`, `await` and aborted transactions
- [ ] 13.2 Generate programs of two modules

## 14. Third search

- [ ] 14.1 Search ten minutes with all steps
- [ ] 14.2 Fix each finding and add its case; repeat until the search finds nothing

## 15. Invalid input (D4, D5)

- [ ] 15.1 Measure instructions and memory for the modules of the corpus and set the limits
- [ ] 15.2 Write the changes of tokens, bytes and objects
- [ ] 15.3 Write the change that replaces a name in a declaration by that of another declaration of the same kind (D11)
- [ ] 15.4 Check status, diagnostics, files and limits in the script, and make failing inputs smaller

## 16. Search with invalid input

- [ ] 16.1 Search ten minutes with each of the three kinds
- [ ] 16.2 Fix each finding and add its case; repeat until the search finds nothing

## 17. Huge sources: generator and script (D10)

- [ ] 17.1 Generate the shapes of declarations and of statements at a given size
- [ ] 17.2 Generate the shapes of expressions, patterns, types, literals, comments and nesting, and the mixture
- [ ] 17.3 Write `compile/fuzz/huge.sh`: compile each shape at two sizes, several at once, compare instructions and memory, and print the growth as a table

## 18. Huge sources: known square growth (D10)

- [ ] 18.1 Find from a trace where the compiler spends the instructions for chains of local variables, and fix it
- [ ] 18.2 Do the same for list literals
- [ ] 18.3 Do the same for the cases of an enum
- [ ] 18.4 Run `compile/run-tests.sh --slow` and `compile/bootstrap.sh`

## 19. Huge sources: search in all shapes (D10)

- [ ] 19.1 Measure the growth of every shape in both profiles, with and without `--optimize`, and note the numbers in the design
- [ ] 19.2 Fix each shape that grows by more than 2.5, and add it to `compile/fuzz/regress/`; repeat until none is left

## 20. Huge sources: 1 MB (D10)

- [ ] 20.1 Compile each shape at 1 MB in the four variants within the default limits, link the objects, and run the programs that print a value
- [ ] 20.2 Test sources that exceed a limit of the object format or of the target
- [ ] 20.3 Fix each finding and add its case at the smallest size that shows it

## 21. Attacks on messages (D7)

- [ ] 21.1 Write a target module with a handler for each kind of parameter type, and one that awaits a reply
- [ ] 21.2 Write the assembly module that sends wrong tags, too few, too many and wrong arguments
- [ ] 21.3 Compare outputs and states in the eight variants

## 22. Attacks on values and rights (D7)

- [ ] 22.1 Use numbers, atoms and lists as capabilities and functions
- [ ] 22.2 Test indexes past the end, failed patterns, `assert` and division by zero
- [ ] 22.3 Test a device that the program does not name

## 23. Last search (D6)

- [ ] 23.1 Search one hour with eight processes and new seeds, with programs and invalid input, and all huge sources once at 1 MB
- [ ] 23.2 Fix what it finds and repeat until an hour finds nothing
- [ ] 23.3 Run all tests: `compile/run-tests.sh --slow`, `compile/bootstrap.sh --optimize-check`, `std/run-tests.sh`, `docc/run-tests.sh` and those of the VS Code extension

## 24. Workflow and documents (D9)

- [ ] 24.1 Choose the seeds and the sizes of the growth check for `--quick`, so that it takes about three minutes
- [ ] 24.2 Add the part `compiler-fuzz` to `.github/parts.sh` and `compiler.yml`
- [ ] 24.3 Describe the tests and the compiling of untrusted sources in `compile/README.md`
- [ ] 24.4 After a push, the workflows pass
