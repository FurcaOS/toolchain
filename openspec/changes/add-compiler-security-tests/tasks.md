Each group is a chunk of at most ten minutes of work, without the time of builds and test runs. The groups that fix what a search found (7, 9, 11, 13 and 16) are the exception: their size depends on the findings. The work starts after `split-compiler-workflow` is merged, on a branch of its own from `main`.

## 1. Known errors: aliases and diagnostics (D8)

- [ ] 1.1 Add the rule on cyclic aliases to §6 of the grammar
- [ ] 1.2 Report cycles in the checker, with error cases for two aliases, one alias and an alias inside a type
- [ ] 1.3 Stop after 100 errors and shorten long source lines, with test cases

## 2. Known errors: patterns and protocols (D8)

- [ ] 2.1 Make string literals match in patterns, with a program that runs
- [ ] 2.2 Make methods of a protocol work on values of a type parameter
- [ ] 2.3 Make default methods of protocols work for records and enums
- [ ] 2.4 Run `compile/run-tests.sh --slow` and `compile/bootstrap.sh`

## 3. Generator: values and statements (D1, D2 step 1)

- [ ] 3.1 Write `compile/fuzz/generate.cpp` with seeds, the tree of numbered statements and its output as text
- [ ] 3.2 Evaluate fixnums as §4.8 says: 63 bits, Euclidean division, shifts
- [ ] 3.3 Test the evaluation against values from the grammar and from uFork's documents

## 4. Script for programs (D3)

- [ ] 4.1 Write `compile/fuzz/fuzz.sh`: build the generator, compile, link and run the eight variants, several programs at once
- [ ] 4.2 Compare with the expected output, and print seed, variant, difference and the command to repeat it
- [ ] 4.3 Add the sample for the other targets and for equal objects

## 5. Smaller failing programs (D6)

- [ ] 5.1 Let the generator leave out statements by number and compute the output again
- [ ] 5.2 Make failing programs smaller in the script
- [ ] 5.3 Check that the tests find an error put into a copy of the optimizer and one put into a copy of the lowering

## 6. Data and patterns (D2 step 2)

- [ ] 6.1 Generate records, enums, tuples, lists, dicts, strings and optionals
- [ ] 6.2 Generate `match` with all kinds of patterns

## 7. First search

- [ ] 7.1 Search ten minutes with steps 1 and 2
- [ ] 7.2 Fix each finding and add its case to `compile/fuzz/regress/`; repeat until the search finds nothing

## 8. Functions and protocols (D2 step 3)

- [ ] 8.1 Generate closures, functions as values, overloads and default values
- [ ] 8.2 Generate operators through methods, generic functions and protocols with default methods

## 9. Second search

- [ ] 9.1 Search ten minutes with steps 1 to 3
- [ ] 9.2 Fix each finding and add its case; repeat until the search finds nothing

## 10. Actors and modules (D2 steps 4 and 5)

- [ ] 10.1 Generate actors with state, `send`, `become`, `await` and aborted transactions
- [ ] 10.2 Generate programs of two modules

## 11. Third search

- [ ] 11.1 Search ten minutes with all steps
- [ ] 11.2 Fix each finding and add its case; repeat until the search finds nothing

## 12. Invalid input (D4, D5)

- [ ] 12.1 Measure instructions and memory for the modules of the corpus and set the limits
- [ ] 12.2 Write the changes of tokens, bytes and objects
- [ ] 12.3 Check status, diagnostics, files and limits in the script, and make failing inputs smaller

## 13. Search with invalid input

- [ ] 13.1 Search ten minutes with each of the three kinds
- [ ] 13.2 Fix each finding and add its case; repeat until the search finds nothing

## 14. Attacks on messages (D7)

- [ ] 14.1 Write a target module with a handler for each kind of parameter type, and one that awaits a reply
- [ ] 14.2 Write the assembly module that sends wrong tags, too few, too many and wrong arguments
- [ ] 14.3 Compare outputs and states in the eight variants

## 15. Attacks on values and rights (D7)

- [ ] 15.1 Use numbers, atoms and lists as capabilities and functions
- [ ] 15.2 Test indexes past the end, failed patterns, `assert` and division by zero
- [ ] 15.3 Test a device that the program does not name

## 16. Last search (D6)

- [ ] 16.1 Search one hour with eight processes and new seeds, with programs and invalid input
- [ ] 16.2 Fix what it finds and repeat until an hour finds nothing
- [ ] 16.3 Run all tests: `compile/run-tests.sh --slow`, `compile/bootstrap.sh --optimize-check`, `std/run-tests.sh`, `docc/run-tests.sh` and those of the VS Code extension

## 17. Workflow and documents (D9)

- [ ] 17.1 Choose the seeds of `--quick`, so that it takes about three minutes
- [ ] 17.2 Add the part `compiler-fuzz` to `.github/parts.sh` and `compiler.yml`
- [ ] 17.3 Describe the tests and the compiling of untrusted sources in `compile/README.md`
- [ ] 17.4 After a push, the workflows pass
