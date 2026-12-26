## Context

Furca has one kind of number, the fixnum, whose width depends on the target: 63 bits on `os`, 31 bits on `js` and `rust`, 15 bits on `fpga`. There are no literals with a fraction, and uFork's assembly library has nothing for fractional numbers. The change `add-operator-overloading` comes first and lets records define operators through methods with fixed names.

What was checked on 2026-12-26 with a prototype of the arithmetic, the current compiler and `furca-emu`:

- **Types.** `x.plus(1)` is a compile error that names `Fixed` and `Fixnum`.
- **Constants.** `const vat = Fixed(raw: 1900)`, lists of them, and `Fixed(raw: 12_5000)` compile, also as exports. A calculated constant such as `whole(5)` does not (rule 2).
- **Numbers with a point.** `12.99` is a syntax error today ("expected a member name after '.', found integer literal"), so giving it a meaning changes no program.
- **What a literal has to do.** With `Fixed` imported under another name, `F(129900)` and `F(-129900)` work in exported constants, in lists of them, as default values and as patterns, and other modules read them from the interface. For `fpga`, `F(129900)` is an error by rule 10.
- **Inferred types.** An exported function whose inferred return type has no name in its module compiles, but a module that uses its result gets the error "the module 'mid' does not give the return type of 'again'; declare it there".
- **A module that imports itself** by its own name compiles when an older object of it is on the search path.
- **Targets.** The prototype builds for all four targets and both profiles. A constant such as 3.1416 does not: its raw value 31416 does not fit 15 bits, so the module cannot export one.
- **Correctness.** 296 random cases on `os` agree with exact results from Python, 105 of them with a product that does not fit a fixnum. A model in Python with wrapping arithmetic of 15, 31 and 63 bits agrees in about 990,000 cases.
- **Cost on `os`**, in instructions, for one call each: `plus` 15, a comparison 13 (as a method `is_less`, which `compare` now replaces), `times` 155, `over` 157, and 946 for an `over` that needs the long way of D4.
- **Size.** The object format puts all methods of a record into one section, so a program that calls one of them holds all. With the eight methods of the prototype, a program grows by about 340 quads. A function that is not used is left out.

## Goals / Non-Goals

**Goals:**

- Calculating with prices, averages and measured values without scaling by hand, written as people write them: `12.99 * whole(count) + 4.5`.
- Mistakes show: mixed types when compiling, a division by zero when running.
- The same results on every target, as far as they fit.

**Non-Goals:**

- Floating-point numbers, functions such as square roots, and conversions of whole numbers that nobody asked for.
- Speed close to that of fixnums for products and quotients.
- Running the module on `js`, `rust` and `fpga` here. It is built for them, but `furca-emu` runs only `os`.

## Decisions

### D1: A record, not another name for a fixnum

`export record Fixed(raw: Fixnum)`. The compiler keeps it apart from whole numbers, and errors name it.

*Alternative:* `type Fixed = Fixnum`. Then the operators work as they are, nothing is allocated, and a `Fixed` can be the key of a dict. But the compiler sees no difference: `price + 1` adds 0.0001, `price * rate` is 10,000 times too large, and both run without a message. These are the mistakes that the module is meant to prevent. The price of the record is a quad for each result, and a call for each operator.

A program that needs the speed can work with `raw` for a while, as in `Fixed(raw: x.raw * 3)` or `Fixed(raw: abs(x.raw))`.

### D2: Decimal, with four places

The scale is 10000, exported as the constant `scale`. People write decimal numbers, so 0.1 and 19.99 have to be exact. Four places are enough for amounts of money with rates and for most measured values.

| Target | Fixnum | Largest `Fixed` |
|---|---|---|
| `os` | 63 bits | 461,168,601,842,738.7903 |
| `js`, `rust` | 31 bits | 107,374.1823 |
| `fpga` | 15 bits | 1.6383 |

*Alternatives:*
- A power of two, such as 16 bits after the point. Scaling would be a shift, but 0.1 would not be exact, and what a program prints would surprise its user.
- Six or nine places. On 31 bits, the range would shrink to ±1,073 or ±1.
- A number of places in each value, as in decimal types elsewhere. Every sum would have to compare the scales, and a type would not say how exact a number is.
- Another scale for each target. A module cannot ask for its target when it is compiled, and results would differ.

### D3: Operators for arithmetic, functions for the rest

`Fixed` has the methods `plus`, `minus`, `times`, `over`, `negated`, `compare` and `equals`, which the operators call, and `round` and `floor`. Because the object format keeps all methods together, only what needs nothing but arithmetic is a method. `to_text` and `parse_fixed` use `std.text` and are functions, as are `whole` and `ratio`, which have no receiver.

There is no function `compare` as in `std.math`, since a map with such keys can be made with `empty(fn (a: Fixed, b: Fixed) => a.compare(b))`. There is no `remainder`: `/` gives the nearest number and not a whole one, so a `%` would not belong to it.

The function for whole numbers is called `whole` and not `fixed`: `fixed(5)` and `Fixed(5)` would differ in one letter and by the factor 10,000. The documentation always writes `Fixed(raw: …)` with the name of the field.

### D4: Exact products

`times`, `over`, `ratio` and `round` use one private function, which computes `a * b / c` for numbers that are not negative, rounded:

1. It takes the multiples of `c` out of `a` and `b`. With `x = a % c` and `y = b % c`, the result is `a / c * b + b / c * x + x * y / c`. The first two parts are whole, and fit when the result does.
2. When `x * y` fits a fixnum, it divides directly. It has fitted exactly when it is not negative and dividing it by `y` gives `x` again.
3. Otherwise it multiplies bit by bit and keeps the remainder below `c`. It compares with `c - x` before it adds, so nothing overflows.

For `times`, `c` is 10000, so step 3 is never needed on 31 and 63 bits. For `over`, the model needed it in about 4 % of its cases with 63 bits and 17 % with 31.

*Alternative:* `a * b / 10000`. On 31 bits it fails for products above 10.7, and on `os` above 46 billion. The result is wrong without a message.

### D5: Rounding to nearest, halves away from zero

This is what people learn for amounts of money, and it treats positive and negative numbers alike. The sign is taken off first and put back at the end.

*Alternatives:* rounding down, as `/` does on fixnums, makes every sum of many products a little too small. Rounding halves to the even digit avoids that best, but `to_text` would turn 0.125 into 0.12, which most readers take for a mistake.

### D6: What can go wrong

- **Division by zero** aborts with `#division_by_zero`. `/` on fixnums gives `undef` with the type `Fixnum`, which would end up inside a `Fixed`.
- **Overflow** wraps around, as `std.math` documents it for `pow`. A check in each `plus` would add to its cost, and an abort would be a rule that the rest of the library does not have.
- **The smallest fixnum** has no positive counterpart, so products and quotients with the smallest `Fixed` are not defined, and it cannot be negated. `+`, `-`, the comparisons and the text form without a number of digits work with it.
- **Reading** gives `undef`, as `parse_decimal` does.

### D7: Text

`to_text(x: Fixed, digits: Fixnum? = undef)` puts the point into the decimal digits of `raw`, filled up with zeros to at least five. That works for the smallest number too. Without `digits` it removes zeros at the end. With `digits` it rounds first with the function of D4.

`parse_fixed` rounds a text with more than four places, although the compiler rejects such a number (D9): a text comes from outside, and its author cannot correct it. It reads the digits before and after the point itself. It counts downwards from 0, as `parse_decimal` does, because there is one more negative number. The fifth decimal place decides about rounding, and later ones are only checked to be digits.

### D8: Tests

`std/tests/fixed_test.furca` compares `raw` values and texts, so that a wrong `equals` cannot hide a wrong result. It has the scenarios of the specification and a table of cases with exact results, among them some for each step of D4. The step `names` of `std/run-tests.sh` also looks for a call `.name(` of every method of an exported record; it cannot see which method an operator calls, so the tests call each method once by its name. The step `pay` gets a program that uses only `+`.

### D9: Numbers with a point are values of `Fixed`

The maintainer asked on 2026-12-26 that a number such as 12.99 or 3.1415 gives a value of type `Fixed` by itself ("auto boxing"), and chose that this holds only for numbers with a point.

```ebnf
FixedLiteral ::= DecimalLiteral '.' [0-9]+
```

At most four digits may follow the point. `.5`, `1.`, `1.5e3` and radixes with a point stay errors, so `2.5.round()` can be read in one way only.

**No conversion of whole numbers.** `price * 3` is an error; one writes `price * 3.0` or `price * whole(count)`. The compiler could turn the literal 3 into 3.0 where a `Fixed` is expected, or even any `Fixnum`. With the second, a number of cents that is added to a price would compile and be 100 times too large. The maintainer chose the simplest rule. The first can be added later without changing the meaning of a program that compiles.

**More than four places** are an error and not rounded, because 3.14159 in a source looks more exact than what the program would calculate with.

*Alternative:* a number with a point as another way to write a fixnum with a scale that the compiler tracks in the type. That would be a second kind of number in every rule of the type system.

### D10: How the compiler gets the type

The parser gives a literal of its own, `Literal.Fixed` with the number times 10000 and its sign, and notes in the module the place of the first one. If there is one, the importer also loads `std.fixed`, and the resolver looks up `Fixed` among its exports. No name is declared in the module, so an own `Fixed` does not collide, and a type annotation needs `import { Fixed } from std.fixed`.

From there on, the literal is a constant record: the checks give it the type of the symbol, the evaluation of constants and patterns treat it as `Fixed(raw: n)`, and the lowering pushes a constant quad, as it does with the pairs of a text. Rule 10 applies to `n`. A `-` directly before the number is folded, as for whole numbers.

An interface keeps the text of a constant or default value. When another module reads `export const vat = 0.19`, the same steps load `std.fixed` for it.

*Alternatives:*
- Rewriting the literal to a call of the constructor in the parser. That is less work, but the errors would speak of 129900 where the source says 12.99.
- `Fixed` as a built-in type, as `Fixnum` is. The compiler would then contain the arithmetic, or call functions of the library by name. A library type keeps it to one name.
- Requiring the import of `Fixed`. That is not what was asked for, and the message about a missing import would be the first thing that a beginner sees.

**In `std.fixed` itself**, such a number is an error, since the module would have to import itself. It writes `Fixed(raw: …)`.

**Exported functions.** `export fn price() = 12.99` in a module that does not import `Fixed` cannot give its return type to other modules. They get the existing message, which says what to do: declare the type.

### D11: Other readers of the language

The extension for Visual Studio Code has a lexer, a parser, inferred types and a grammar for highlighting of its own; all of them learn the literal. `furca-docc` uses the lexer of the compiler. The book has a definition for highlighting and a copy of the grammar on its own branch; its change gets a note.

The committed stage 0 does not know the literal. `compile/` and `link/` do not use it, so the seed stays as it is.

## Risks / Trade-offs

- [`price * 3` is an error that beginners will meet] → The message names both types, and the documentation has the two ways to write it.
- [A module uses `std.fixed` without naming it] → The error for a missing module points to the number, and `std.fixed` is among the imports in the object.
- [The compiler knows a module of the library] → Only its name, the name `Fixed` and the scale. A test compiles a number with a point and compares its `raw` with the constant `scale`.
- [15 and 31 bits are not run here] → The algorithm was checked in a model of these widths, uses no literal above 10000, and builds for all targets. An emulator for these targets is not part of this repository.
- [Four places are too few for someone] → `raw` and the algorithm allow a module of one's own.
- [Products cost about 75 times as much as those of fixnums] → The documentation says so. Sums and comparisons are cheap.
