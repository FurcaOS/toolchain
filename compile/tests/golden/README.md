# Expected dumps of the stage tests

For each source in `sources.txt`, with the prefix of its files:

| File | Content |
|---|---|
| `tokens.txt` | the tokens and the lexer's diagnostics |
| `ast.txt` | the syntax tree and the parser's diagnostics |
| `<target>.diag` | what `furca compile` prints, and its exit status when it is not 0 |
| `<target>.ir` | the IR, when the module compiles |
| `<name>.render` | error cases only: the source issues, a note on each line and a warning at the end, rendered |

The files were written by the compiler in Swift, which the branch `swift-compiler` keeps. `tests/write_corpus.sh` copies them to `compile/build/fixtures`. After a change to the compiler that is meant to change them, `FURCA_UPDATE_GOLDEN=1 compile/run-tests.sh --slow` writes the token, syntax tree, IR and `os` diagnostic dumps again; the `.render` files and the diagnostics for other targets are changed by hand.
