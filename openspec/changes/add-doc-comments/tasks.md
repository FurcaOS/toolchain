Each group is a chunk of at most ten minutes of work, without the time of long test runs. Nothing in `compile/furca/`, `link/furca/` or `seed/` changes.

## 1. Skeleton (D1)

- [x] 1.1 Start a branch `add-doc-comments` from `main`
- [x] 1.2 `docc/furca/docc/main.furca`, which reads a request, and `docc/build.sh`, which builds `docc/build/furca-docc.elf` with stage 0
- [x] 1.3 `docc/run-tests.sh` with a first test

## 2. Request and wrapper (D6)

- [x] 2.1 Module for the request: files with their module names, output directory, `--private`
- [x] 2.2 `docc/furca-docc`: options, module names from `--root`, directories, exit statuses
- [x] 2.3 Tests of the command line, a file outside the root and a missing file

## 3. Finding comments (D2, D3)

- [x] 3.1 Scanner for the gaps between tokens: range, form, next token, whether the comment starts its line
- [x] 3.2 Tests: both forms, nesting, dividers, strings, commented-out code

## 4. Attaching comments (D4)

- [x] 4.1 Collect the declarations and members of a module with the start of their first token, `export` and `case` included
- [x] 4.2 Attach the comments; several to one declaration, one to several cases
- [x] 4.3 Test with a module that documents every kind of declaration

## 5. Errors (D5)

- [x] 5.1 Report misplaced comments and syntax errors of all modules; write nothing after an error
- [x] 5.2 An error case for each scenario of the requirement "Errors"

## 6. Reading the text (D8)

- [x] 6.1 Remove markers, leading asterisks and common indentation; join several comments
- [x] 6.2 Tests in a file of examples that the extension can use too

## 7. Markdown blocks (D8)

- [x] 7.1 Paragraphs, headings, lists and fenced code
- [x] 7.2 Tests, with unclosed fences and empty text

## 8. Markdown in lines, and safety (D8, D9)

- [x] 8.1 Code, emphasis, strong emphasis and links; escaping of all text and attributes
- [x] 8.2 Tests: unmatched markers, HTML, `javascript:` and `data:` links

## 9. Signatures (D7)

- [x] 9.1 Print a declaration without its body and comments, on one line, with the spacing of the source
- [x] 9.2 Tests for every kind of declaration, with signatures over several lines and constants with long values

## 10. Pages (D7)

- [x] 10.1 Page of a module: groups by kind, members, anchors, overloads, `--private`
- [x] 10.2 Index and style sheet, light and dark
- [x] 10.3 Committed pages of the test module; look at them in a browser

## 11. Whole output (D11)

- [x] 11.1 Checker for balanced tags, relative links, anchors and scripts
- [x] 11.2 Write the pages of all modules of `std/`, check them, and compare two runs byte for byte
- [x] 11.3 Test: the same module with `///` and with `// ` gives the same object but for the digest of the source, and the compiler accepts misplaced ones

## 12. Extension: hover (D10)

- [x] 12.1 Find the documentation above a declaration and read it, with the examples of 6.2
- [x] 12.2 Show it, otherwise the `//` lines; tests for both and for an imported declaration

## 13. Extension: editing (D10)

- [x] 13.1 Scopes in `furca.tmLanguage.json`, with tests that include dividers
- [x] 13.2 Rules for Enter, tried by hand in an Extension Development Host
- [x] 13.3 README of the extension; `npm test` passes

## 14. Documents and CI

- [x] 14.1 `docc/README.md`: forms, places, command, Markdown subset; entry in the main `README.md`
- [x] 14.2 Note in `docs/dev/grammar.md` §3.2; the productions stay
- [x] 14.3 Steps and path `docc/**` in `compiler.yml`

## 15. Finish

- [x] 15.1 `docc/run-tests.sh` passes; `git diff main` shows no change in `compile/furca/`, `link/furca/` and `seed/`
- [x] 15.2 `openspec validate add-doc-comments --strict`
- [x] 15.3 After a push, the compiler workflow passes on Linux

## 16. Tags (D8a)

- [x] 16.1 Module `furca.docc.tags`: split the text at its tags and render them
- [x] 16.2 Links for the names after `@see`
- [x] 16.3 Test module `demo.tags` with committed pages; style sheet and page checker
- [x] 16.4 `docc/README.md`: the tags and their rules
