# furca-ir-optimization Specification

## Purpose

The optimizer of the Furca compiler written in Furca: its option, its passes, and what they preserve.

## Requirements

### Requirement: Optimize option
With `--optimize` or `-O`, the Furca compiler SHALL optimize the IR of the module after lowering and before writing. Both the object and the IR JSON SHALL hold the optimized IR, and the DWARF SHALL describe it. Without the option, the compiler SHALL not change the IR.

#### Scenario: Without the option
- **WHEN** a module is compiled without `--optimize`
- **THEN** its object equals the Swift compiler's, as `furca-self-hosted-compiler` requires

#### Scenario: With the option
- **WHEN** `examples/program.furca` is compiled with `--optimize`
- **THEN** its IR has no more instructions than without the option, and it runs with no more instructions in `furca-emu --stats`

### Requirement: Behaviour is preserved
An optimized module SHALL behave as the unoptimized module does:
- the same messages sent and the same output on every device;
- the same results;
- the same kind of every abort;
- the reason of a generated abort keeps its kind, and its site points at an instruction that pushes a reason of that kind.

Only the number of instructions run, the memory used, and the addresses in ROM MAY differ.

#### Scenario: Corpus runs
- **WHEN** every runnable program of the corpus is compiled with and without `--optimize`, linked and run in `furca-emu`
- **THEN** each pair of runs prints the same output and ends the same way

#### Scenario: Compiler compiled with optimization
- **WHEN** the Furca compiler is compiled with `--optimize` and linked
- **THEN** it compiles the agreement corpus to the same bytes as the Swift compiler

### Requirement: Passes
The optimizer SHALL apply these passes in this order, repeated until none changes the IR, for at most 16 rounds:
1. **Jump threading.** Links through `jump`, or to an `if` on a constant, go straight to their destination.
2. **Constant folding.** `alu` and `cmp` on fixnum constants become one `push` when the result is exact and fits the target's fixnum. A division by 0 is never folded.
3. **Stack peepholes:**
   - `push x, drop 1` and `dup 1, drop 1` vanish;
   - `drop m, drop n` becomes `drop m+n`;
   - `pick 1` becomes `dup 1`;
   - `roll 1` and `roll -1` vanish.
4. **Sharing.** Equal instructions with equal successors are merged.
5. **Dead instructions.** Instructions that no definition reaches are removed.

#### Scenario: Folding
- **WHEN** a constant expression `2 + 3` is lowered to `push 2, push 3, alu add`
- **THEN** the optimized IR holds `push 5` in their place

#### Scenario: No folding of a division by zero
- **WHEN** an expression divides a constant by the constant 0
- **THEN** the division is kept, and fails at run time as without `--optimize`

### Requirement: Debug builds keep the DWARF exact
In a debug build, the optimizer SHALL apply only changes that keep the DWARF exact (base §9):
- sharing SHALL merge only instructions with equal debug ranges;
- a peephole SHALL not change a depth on which a variable's location depends;
- a folded variable SHALL get `DW_AT_const_value`.

#### Scenario: Sharing in a debug build
- **WHEN** two generated abort sequences from different source positions are equal apart from their debug ranges
- **THEN** they stay separate in a debug build, and are merged in a release build

### Requirement: Verified result
After each round, the optimizer SHALL check:
- that every link resolves;
- that the depths of the IR agree along every edge;
- that no instruction without a continuation gains one.

A failed check SHALL be an internal error, ending with an abort other than `#compile_failed` and writing nothing.

#### Scenario: Verifier failure
- **WHEN** a pass leaves a link to a removed instruction
- **THEN** the compiler writes no object and the wrapper reports an internal error

### Requirement: Deterministic optimization
The optimized IR SHALL depend only on the input IR and the profile.

#### Scenario: Two optimized runs
- **WHEN** a module is compiled twice with `--optimize`
- **THEN** both objects are byte-identical
