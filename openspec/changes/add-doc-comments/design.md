## Context

The lexer of the compiler skips comments. Its tokens carry their start and end in code points, and the nodes of the syntax tree carry their ranges. The modules of `compile/furca/compile/` are ordinary Furca modules: test programs import them, and the assembler already shares many of them.

Programs of the toolchain follow one pattern: a shell wrapper creates directories and writes a request on standard input, and an image in `furca-emu` reads and writes files through the file-system device. That device can neither list nor create directories.

## Goals / Non-Goals

**Goals:**
- Documentation comments that only a dedicated program interprets.
- HTML that a browser opens from disk, without a server or scripts.
- One definition of the syntax of Furca: that of the compiler.

**Non-Goals:**
- Those of the proposal.

## Decisions

### D1: A program of its own in `docc/`

`furca-docc` is a sibling of `compile/` and `link/`: `docc/furca-docc` is the wrapper, `docc/furca/docc/` holds the modules, and `docc/build.sh` makes `docc/build/furca-docc.elf`. The build uses the compiler and linker in `seed/`, as the test programs of `compile/` do, so it needs only the release build of `furca-emu`.

It is written in Furca, like the rest of the toolchain. Rejected: Node.js or Python, which would need a second parser and a new dependency. Rejected: an option of `furca-compile`, since the compiler is not to handle documentation.

### D2: Parser as a library, comments from the gaps

`furca-docc` calls `tokenize` and `parse` of the compiler, unmodified. Everything between the end of one token and the start of the next is whitespace and comments, so its own small scanner reads only these gaps. It cannot mistake the `///` in a string for a comment.

Rejected: letting the lexer return comments. It would be less code, but the compiler would then handle documentation. Rejected: a separate parser, which would drift from the grammar.

### D3: What counts as a documentation comment

- `///` not followed by another `/`.
- `/**` not followed by `*` or `/`.

So `//////`, `/*****` and `/**/` stay ordinary comments, and dividers keep working. Inside an ordinary comment nothing is documentation, so documented code can be commented out.

### D4: Where it is allowed

Before the first token of a declaration that the HTML can show:

- at the top of a module: constants, type aliases, functions, records, enums, protocols, projections, mixins, actors, `boot` and `test`, before `export` if there is one;
- members: methods, `case`, handlers, events, and the `let` and `var` fields of actors and mixins.

It must be the first thing on its line apart from other comments. Otherwise the comment in `const a = 1  /// the first` would silently document the next declaration. The declaration may follow on the same line.

Several documentation comments before one declaration belong to it together, also with blank lines or ordinary comments between them. `case A, B` documents both cases.

Local functions and the members of behavior expressions are inside bodies. No page shows them, so documentation there is an error too.

To attach comments, the program collects the start of the first token of each such declaration from the tree. `TopItem` does not record where `export` stands, nor `EnumCase` where `case` does, so it takes the token before the node when that is `export` or `case`. A documentation comment whose next token is not among these starts is misplaced.

### D5: Errors come from `furca-docc` alone

A misplaced comment is an error of `furca-docc`, with exit status 1 and no output. The compiler accepts it, so documentation can never break a build. Syntax errors are reported with the messages of the compiler's parser. There is no semantic analysis: imports need not exist, and a module with type errors can be documented.

The errors of all modules are reported in one run:

```
std/list.furca:12:5: error: a documentation comment comes before a declaration, on a line of its own; use '//' or '/*' for other comments
```

### D6: The command

```
docc/furca-docc FILE... [--root DIR] [--output DIR] [--private] [--docc IMAGE]
```

- The name of a module comes from its path below `--root`, by default the current directory: `std/list.furca` is `std.list`, as imports name it.
- `--output` is by default `doc`.
- `--private` adds the declarations that are not exported, `boot`, `test` and the fields of actors and mixins. Without it, a page shows what other modules can use.
- Files are named one by one, and the shell expands `std/*.furca`. Reading directories would also pick up tests and build outputs.

Exit statuses are those of `furca-compile`: 0, 1 for errors in the modules, 2 for a wrong command line, otherwise an internal error. Paths with spaces or `#` are refused, as by the other wrappers.

### D7: The HTML

```
doc/index.html              the modules, with the names of their declarations
doc/style.css
doc/modules/std.list.html   one page for each module
```

- A page lists the declarations by kind, in the order of the source, each with its signature and documentation, and its members below it. Declarations without documentation appear with their signature, so that a page is complete.
- A signature is the source up to the body, on one line, without comments. The source's own spacing between tokens decides where a space goes. A constant shows its value when that fits on its line in the source.
- Every declaration has an anchor made of its kind and name, such as `#fn-reverse` or `#record-Point.fn-area`. Overloads get `-2`, `-3` in the order of the source.
- Pages use relative links and semantic HTML, are readable without the style sheet, follow the light or dark setting of the browser, and contain no scripts.
- Pages carry no time or absolute path, so the same input gives the same bytes.
- Modules have a directory of their own, so that a module called `index` cannot overwrite the index.

### D8: The text

- `///`: the text after the marker, without one leading space.
- `/** … */`: the text between the markers. Each line after the first loses its leading whitespace with one `*` and one following space. When these lines have no leading `*`, they lose the indentation that they have in common. Empty lines at the start and end are dropped.
- Several comments are joined by a line break.

The result is a subset of Markdown: paragraphs, `#` headings, lists with `-`, `*` or numbers, fenced code, `code`, `*emphasis*`, `**strong**` and `[text](target)`. Anything else is shown as written, never an error. Nested lists, tables and reference links are left out until someone needs them.

### D8a: Tags

`@param`, `@return`, `@see`, `@since`, `@deprecated`, `@author` and `@version` start a line outside fenced code, as in Javadoc. The text of a tag goes on up to the next one and is Markdown too. The page shows `@deprecated` before the description and the others after it, grouped by tag.

- `@see` followed by one name links to the declaration or module when the pages of the run show it. The name is looked up from the inside out: in the declaration, those around it, the module, then as a full name. Any other text is shown as text.
- Nothing about a tag is an error, as for all other markup. Unknown tags are shown as written, which keeps an `@` in ordinary text harmless. Tags without a text are left out, except for `@deprecated`, which says enough alone.
- Rejected: checking `@param` against the signature. It would make text an error for the first time; it can be added when it is missed.

### D9: Safe output

All text from the source is escaped, also inside code and attributes, and HTML in a comment is shown as text. Link targets are limited to `http:`, `https:`, `mailto:`, relative paths and `#`; others are shown as text. Documentation of foreign modules thus cannot put a script into a page.

### D10: The extension

It gets the scopes `comment.line.documentation.furca` and `comment.block.documentation.furca`, continues both forms on Enter, and shows the text in hovers by the rules of D8. Without this, hovers would show the third slash of `///` as text. A declaration without documentation keeps showing the `//` lines above it. The extension does not report misplaced comments: its errors are those of the compiler.

### D11: Tests

`docc/run-tests.sh` compares pages with committed ones, runs the error cases, and builds pages for all of `std/`, which shows that real modules work. A checker in the tests verifies that tags are balanced and that every relative link and anchor exists. One test compiles the same module with documentation comments and with ordinary ones and compares the objects, which may differ only in the digest of the source text that the module note holds.

## Risks / Trade-offs

- [`furca-docc` depends on internal modules of the compiler, so a change there can break it] → The workflow that tests the compiler also builds and tests `docc/`.
- [Misplaced comments go unnoticed when nobody runs `furca-docc`] → Accepted: it follows from keeping the compiler out. Projects can run `furca-docc` in their CI.
- [Pages of modules that no longer exist stay in the output directory] → `furca-docc` never deletes files; the README says to remove the directory first.
- [The pages of `std` show few texts at first, because its comments use `//`] → Converting them is a change of its own; signatures appear at once.
- [The extension and `furca-docc` read the text differently] → Both are tested with the same examples of D8.

## Migration Plan

Additive. Removing `docc/` undoes the change, and sources with documentation comments keep compiling. The seed images need no update.

## Open Questions

None.
