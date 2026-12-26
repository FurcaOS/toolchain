# vscode-extension Specification

## Purpose

Support for the Furca language in the extension for Visual Studio Code. So far, this covers documentation comments only.

## Requirements

### Requirement: Documentation in hovers
A hover over a name SHALL show the documentation comments of its declaration as Markdown below the declaration, with the forms and the reading of the text that the `furca-docc` specification defines. For a declaration without documentation it SHALL show the ordinary `//` lines directly above it, as before.

#### Scenario: Line form
- **WHEN** the user hovers over a call of a function with the lines `/// Adds.` and `/// Never fails.` above it
- **THEN** the hover shows the signature and the two lines without the markers

#### Scenario: Block form
- **WHEN** the declaration has a `/** … */` comment whose lines start with ` * `
- **THEN** the hover shows its text without the markers and the leading ` * `

#### Scenario: Imported declaration
- **WHEN** the documented declaration is in another module of the workspace
- **THEN** the hover shows the same documentation there

#### Scenario: Ordinary comment
- **WHEN** the declaration has only a `//` line above it
- **THEN** the hover shows the text of that line

### Requirement: Editing documentation comments
The extension SHALL give documentation comments scopes of their own, `comment.line.documentation.furca` and `comment.block.documentation.furca`, and leave dividers such as `////` with the scopes of ordinary comments. A line break after text in a `///` line SHALL start the next line with `/// `, and one inside a documentation block SHALL start it with ` * `.

#### Scenario: Highlighting
- **WHEN** a file contains the lines `/// a`, `/** b */`, `//// c` and `// d`
- **THEN** the first two have documentation scopes and the last two the scope of ordinary line comments

#### Scenario: Next line
- **WHEN** the user presses Enter at the end of `/// Adds.`
- **THEN** the new line starts with `/// `

### Requirement: Numbers with a point
The extension SHALL highlight a number with a point as one number, SHALL accept and reject the same forms as the compiler, and SHALL show the type `Fixed` for names whose value is such a number.

#### Scenario: Hover
- **WHEN** the user hovers over `price` in `let price = 12.99`
- **THEN** the hover shows the type `Fixed`

#### Scenario: Too many places
- **WHEN** a document contains `3.14159`
- **THEN** the extension reports the same error as the compiler
