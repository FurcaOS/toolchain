## MODIFIED Requirements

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
