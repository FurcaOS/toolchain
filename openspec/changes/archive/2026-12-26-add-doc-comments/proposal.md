## Why

Furca has only ordinary comments, and no way to get documentation out of the source. Whoever uses a module, such as those of `std`, has to read its code. Documentation comments and a program that turns them into HTML close this gap.

## What Changes

- Define documentation comments in two forms: `/// text` up to the end of the line, and `/** text */`, which may span lines and nests like other block comments.
- Allow them only directly before a declaration: those at the top of a module, before their `export`, and the members of records, enums, protocols, mixins and actors.
- Add `furca-docc`, a program written in Furca that reads modules and writes HTML files: an index, a page for each module and a style sheet. It runs in `furca-emu`, as the compiler does.
- `furca-docc` reports a documentation comment anywhere else as an error with its position.
- `furca-docc` reads the tags `@param`, `@return`, `@see`, `@since`, `@deprecated`, `@author` and `@version`.
- The compiler and the assembler do not change. For them, documentation comments remain ordinary comments, wherever they stand.
- The VS Code extension highlights documentation comments and shows their text in hovers.

## Capabilities

### New Capabilities

- `furca-docc`: the forms and places of documentation comments, the command, the HTML that it writes, and its errors.
- `vscode-extension`: how the extension for Visual Studio Code highlights and shows documentation comments. The rest of the extension has no specification yet and is not covered.

### Modified Capabilities

None.

## Non-goals

- Any change to the compiler, the assembler, the linker or the object format.
- Documentation of assembly modules.
- Documentation of modules as a whole, imports, parameters, the fields in the parentheses of records and enum cases, and anything inside function and handler bodies.
- Links from the types in a signature to their declarations, a search, and syntax highlighting in the HTML.
- Tags other than those above, and checking the names after `@param` against the signature.
- Tags in the hovers of the VS Code extension, which show them as written.
- Output formats other than HTML.
- Rewriting the comments of `std/`, `link/` and `compile/` as documentation comments.

## Impact

- New directory `docc/`: the wrapper `furca-docc`, its modules, a build script, tests and a README.
- `docc/` imports modules of `compile/` and `link/`, such as the lexer and the parser, without changing them.
- `docs/dev/grammar.md` §3.2: a note that defines the forms and refers to `furca-docc`; the productions stay.
- `editors/vscode/`: highlighting, hover, language configuration, tests and README.
- `.github/workflows/compiler.yml`: builds and tests `docc/`.
- `README.md`: an entry for `docc/`.
