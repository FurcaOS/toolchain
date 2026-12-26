# furca-parsing Specification

## Purpose

Lexing and parsing of Furca source into a syntax tree with source positions, and syntax diagnostics.

## Requirements

### Requirement: Source text validation
The lexer SHALL accept source text in UTF-8 and SHALL reject control characters other than tab and line breaks, and the bidirectional formatting characters of grammar §3.1, everywhere in the text, comments and string literals included.

#### Scenario: Bidirectional control character in a comment
- **WHEN** a source file contains U+202E inside a line comment
- **THEN** the compiler reports an error at the position of that character and writes no output files

#### Scenario: Invalid UTF-8
- **WHEN** a source file contains a byte sequence that is not valid UTF-8
- **THEN** the compiler reports an error naming the byte offset of the sequence

### Requirement: Tokens
The lexer SHALL produce the tokens of grammar §3 by the longest-match rule: identifiers and keywords, decimal and radix integer literals, numbers with a point, character, string and symbol literals, operators and punctuators. It SHALL skip whitespace, line comments and nested block comments.

A number with a point SHALL be a decimal integer literal, a point, and one to four decimal digits, without anything between them. A point that no digit follows SHALL NOT belong to a number. More than four digits after the point SHALL be an error.

#### Scenario: Radix literal
- **WHEN** the source contains `16#F0a1`
- **THEN** the lexer produces one integer literal with the value 61601

#### Scenario: Digit out of range
- **WHEN** the source contains `2#102`
- **THEN** the compiler reports an error that the digit 2 is not valid in radix 2

#### Scenario: Nested block comment
- **WHEN** the source contains `/* a /* b */ c */ x`
- **THEN** the lexer produces only the identifier `x`

#### Scenario: Assembly spelling of a literal
- **WHEN** the source contains `#t` or `#nil`
- **THEN** the compiler reports an error that suggests `true` or `nil`

#### Scenario: Number with a point
- **WHEN** the source contains `12.99`, `0.05` and `1_000.5`
- **THEN** the lexer produces one token for each

#### Scenario: Too many places
- **WHEN** the source contains `3.14159`
- **THEN** the compiler reports at the number that it has more than four places after the point

#### Scenario: Method of a number
- **WHEN** the source contains `2.5.round()`
- **THEN** the parser reads a call of the method `round` of the number 2.5

#### Scenario: Not a number with a point
- **WHEN** the source contains `.5`, `1.`, `007.5` or `1.5e3`
- **THEN** the compiler reports an error for each

### Requirement: Semicolon insertion
The lexer SHALL insert `;` tokens at line breaks and at the end of the input by the rule of grammar §3.3: after an ending token, unless the first token after the line break is a continuing token.

#### Scenario: Line starting with a binary operator
- **WHEN** a line ends with `a` and the next line starts with `+ b`
- **THEN** no `;` is inserted and the expression is `a + b`

#### Scenario: Line starting with unary minus
- **WHEN** a line ends with `a` and the next line starts with `-b`
- **THEN** a `;` is inserted and `-b` is a new statement

#### Scenario: Line ending with a closing angle bracket
- **WHEN** a line ends with `assert x is List<Fixnum>`
- **THEN** a `;` is inserted after `>`

### Requirement: Syntax tree
The parser SHALL build a syntax tree for every construct of the syntactic grammar of grammar §4 and Appendix A, applying the disambiguation rules of grammar §5, and SHALL record for every node its start and end position in code points from the start of the source.

#### Scenario: Nested type arguments
- **WHEN** the source contains `let xs: List<List<Fixnum>> = []`
- **THEN** the parser splits `>>` into two `>` tokens and builds a nested type node

#### Scenario: Grouping and tuples
- **WHEN** the source contains `(a)` and `(a, b)`
- **THEN** the first is a parenthesized expression and the second a tuple

#### Scenario: Positions in code points
- **WHEN** a node follows the text `"é"` on the same line
- **THEN** its recorded position counts `é` as one code point

#### Scenario: Chained comparison
- **WHEN** the source contains `a < b < c`
- **THEN** the compiler reports an error that comparisons do not chain

### Requirement: Syntax error recovery
The parser SHALL report every syntax error with its position and SHALL resume after it at the next statement or declaration, so that one run reports independent errors together.

#### Scenario: Two independent errors
- **WHEN** a module has syntax errors in two different functions
- **THEN** the compiler reports both errors in one run and writes no output files

### Requirement: Grammar conformance tests
The parser SHALL parse every example of grammar §8 without errors.

#### Scenario: Grammar examples
- **WHEN** the test suite runs the parser on the examples of grammar §8.1 to §8.8
- **THEN** each parses without a diagnostic
