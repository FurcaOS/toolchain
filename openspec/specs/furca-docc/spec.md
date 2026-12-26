# furca-docc Specification

## Purpose

Documentation comments in Furca source, and the program `furca-docc` that turns them into HTML.

## Requirements

### Requirement: Forms of documentation comments
`furca-docc` SHALL recognize two forms of documentation comments: a line comment that starts with `///` and whose next character is not `/`, and a block comment that starts with `/**` and whose next character is neither `*` nor `/`. A documentation block SHALL nest and end as every block comment does. All other comments, and all text inside ordinary comments and literals, SHALL NOT be documentation.

#### Scenario: Both forms
- **WHEN** `/// The origin.` stands above one exported constant and `/** The unit. */` above another
- **THEN** the page of the module shows "The origin." and "The unit." with these constants

#### Scenario: Nested comment
- **WHEN** a module contains `/** a /* b */ c */ export fn f() -> Fixnum = 1`
- **THEN** the documentation of `f` ends at the second `*/`

#### Scenario: Dividers and literals
- **WHEN** a function body contains the lines `////////`, `/********/` and `/**/` and the string `"/// no"`
- **THEN** `furca-docc` reports no error

#### Scenario: Documented code that is commented out
- **WHEN** `/*` and `*/` enclose a function with a `///` line above it
- **THEN** `furca-docc` reports no error, and the page shows neither the function nor its documentation

### Requirement: Independence of the compiler and assembler
The compiler and the assembler SHALL NOT treat documentation comments differently from other comments: they SHALL accept them wherever a comment may stand, and the comments SHALL NOT affect the objects beyond what ordinary comments of the same extent do.

#### Scenario: Same object
- **WHEN** a module is compiled once with `///` and once with `// ` at the start of the same comment lines
- **THEN** both compilations write the same object, except for the digest of the source text in the module note (object format §5.5)

#### Scenario: Misplaced comment in the compiler
- **WHEN** a module has a `///` line above a statement
- **THEN** the compiler compiles it without a diagnostic

### Requirement: Places of documentation comments
A documentation comment SHALL belong to the declaration whose first token follows it. `furca-docc` SHALL accept it before:

- a declaration at the top of a module, before its `export` if it has one: constants, type aliases, functions, records, enums, protocols, projections, mixins, actors, `boot` and `test`;
- a member of a declared record, enum, protocol, mixin or actor: methods, `case`, handlers, events, and fields declared with `let` or `var`.

It SHALL be the first thing on its line apart from other comments. Several before one declaration SHALL belong to it together, in the order of the source, also with blank lines or ordinary comments between them. Documentation before `case` SHALL belong to each case that this `case` declares.

#### Scenario: Every kind of declaration
- **WHEN** a module has documentation above one declaration of each kind listed, and `furca-docc` runs with `--private`
- **THEN** the page shows each of these texts with its declaration

#### Scenario: Several comments
- **WHEN** a `///` line, a blank line, a `//` line and a `/** … */` comment stand in this order above an actor
- **THEN** the page shows the texts of the first and the last with the actor, in this order

#### Scenario: Several cases
- **WHEN** `/// A direction.` stands above `case Left, Right`
- **THEN** the page shows the text with both cases

### Requirement: Errors
`furca-docc` SHALL report an error for each documentation comment that belongs to no declaration by the rules above, at the position of its opening characters, and SHALL report the syntax errors of the modules with the messages of the compiler. It SHALL report the errors of all modules in one run, exit with status 1 and write no page. It SHALL NOT analyze types or read imported modules. For a module with syntax errors, it SHALL report only these.

#### Scenario: Misplaced comments
- **WHEN** documentation comments stand above an import, a statement, a local function, a parameter and a field in the parentheses of a record, between `export` and `fn`, and before the `}` of an actor
- **THEN** `furca-docc` reports an error at each of them

#### Scenario: After code on the same line
- **WHEN** the line `const a = 1  /// the first` is followed by the line `const b = 2`
- **THEN** `furca-docc` reports an error at the `///`

#### Scenario: Errors in two modules
- **WHEN** one module has a syntax error and another a misplaced comment
- **THEN** both errors are reported, the exit status is 1, and the output directory has no pages

#### Scenario: Missing import
- **WHEN** a module imports a module that does not exist
- **THEN** `furca-docc` writes its page without a diagnostic

### Requirement: Command
`docc/furca-docc FILE... [--root DIR] [--output DIR] [--private]` SHALL write the documentation of the named modules. The name of a module SHALL be its path below `--root`, by default the current directory, with dots and without `.furca`. The output directory SHALL be `doc` by default and SHALL be created when missing. The exit status SHALL be 0 after success, 1 for errors in the modules or in reading and writing files, 2 for a wrong command line, and otherwise that of `furca-emu` after an internal error.

#### Scenario: Module names
- **WHEN** `docc/furca-docc std/list.furca std/text.furca --output out` runs at the root of the repository
- **THEN** it writes `out/index.html`, `out/style.css`, `out/modules/std.list.html` and `out/modules/std.text.html`

#### Scenario: File outside the root
- **WHEN** a named file is not below `--root`
- **THEN** `furca-docc` reports it and exits with status 2

#### Scenario: Unreadable file
- **WHEN** a named file does not exist
- **THEN** `furca-docc` names the file and exits with status 1

### Requirement: Pages
The index SHALL link to the page of each module and name its declarations. The page of a module SHALL show its exported declarations and their members by kind, in the order of the source, each with an anchor, its signature without the body and comments, and its documentation. Declarations without documentation SHALL be shown too. With `--private`, a page SHALL also show the declarations that are not exported, `boot`, `test`, and the fields of actors and mixins.

#### Scenario: Undocumented function
- **WHEN** an exported function has no documentation
- **THEN** the page shows its signature

#### Scenario: Private function
- **WHEN** a function is not exported
- **THEN** its page shows it only with `--private`

#### Scenario: Overloads
- **WHEN** a module exports two functions with the same name
- **THEN** both are shown, with different anchors

#### Scenario: Links
- **WHEN** the pages for all modules of `std` are written
- **THEN** every relative link in them leads to an existing file and anchor

### Requirement: Self-contained and reproducible output
The pages SHALL be valid UTF-8 HTML that a browser shows from disk, SHALL load nothing but the style sheet beside them, and SHALL contain no scripts. They SHALL contain no time and no absolute path, so that the same input gives the same bytes.

#### Scenario: Two runs
- **WHEN** `furca-docc` runs twice with the same files and different output directories
- **THEN** the files in both directories are the same byte for byte

### Requirement: Text of documentation comments
`furca-docc` SHALL read the text as follows: for `///`, what follows the marker without one leading space; for a block, what stands between the markers, where each line after the first loses its leading whitespace with one `*` and one following space, or, when these lines have no leading `*`, the indentation that they have in common, and where empty lines at the start and end are dropped. It SHALL join the texts of several comments by a line break. It SHALL render paragraphs, `#` headings, unnested lists, fenced code, code spans, emphasis, strong emphasis and inline links as Markdown does, and SHALL show all other text as written.

#### Scenario: Markdown in a line form
- **WHEN** consecutive `///` lines hold a paragraph with `` `code` ``, an empty line and two lines that start with `- `
- **THEN** the page has a paragraph with a code element and a list with two items

#### Scenario: Block with leading asterisks
- **WHEN** the lines of a `/** … */` comment start with ` * `
- **THEN** the page shows the text without the asterisks

#### Scenario: Unknown markup
- **WHEN** a documentation comment contains `@unknown`, `@param` inside a line, or an unmatched backtick
- **THEN** the page shows these characters, and there is no error

### Requirement: Tags
`furca-docc` SHALL read `@param`, `@return`, `@see`, `@since`, `@deprecated`, `@author` and `@version` at the start of a line outside fenced code as tags, whose text goes on up to the next tag and is rendered like other text. The page SHALL show `@deprecated` before the description and the other tags after it, grouped by tag and in the order of the source, with the first word after `@param` as the name of the parameter. A single name after `@see` SHALL become a link when a page of the same run shows the declaration or module, looked up in the declaration, those around it, the module, and as a full name. Tags without a text SHALL be left out, except for `@deprecated`.

#### Scenario: Parameters
- **WHEN** a function has two `@param` lines and the second goes on in the next line
- **THEN** the page lists both names, the second with the text of both lines

#### Scenario: Deprecated
- **WHEN** a declaration has a description followed by `@deprecated` without a text
- **THEN** the page marks it as deprecated before the description

#### Scenario: Reference
- **WHEN** a method has `@see get` and its record has a method `get`
- **THEN** the page has a link to this method

#### Scenario: Reference to something not shown
- **WHEN** `@see secret` names a function that is not exported, and `furca-docc` runs without `--private`
- **THEN** the page shows the name without a link

#### Scenario: Tag in code
- **WHEN** fenced code has a line that starts with `@param`
- **THEN** the line stays part of the code

### Requirement: Safe pages
`furca-docc` SHALL escape all text that it takes from the source, and SHALL make links only for targets with `http:`, `https:` or `mailto:`, relative paths and fragments.

#### Scenario: HTML in a comment
- **WHEN** a documentation comment contains `<script>alert(1)</script>`
- **THEN** the page shows this as text and has no script element

#### Scenario: Link with another scheme
- **WHEN** a documentation comment contains `[x](javascript:alert(1))`
- **THEN** the page has no link with that target
