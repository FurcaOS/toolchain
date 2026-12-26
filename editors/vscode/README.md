# Furca for Visual Studio Code

Language support for `.furca` files: syntax highlighting and a language server.

## Features

- **Highlighting**, bracket matching, auto-closing, indentation, comment toggling, documentation comments that go on in the next line, and folding by indentation and `// region` … `// endregion`.
- **File icon** for `.furca` files, in file icon themes that show the icons of languages. `assets/icon.png` is a square, smaller copy of `assets/furca-logo.png`.
- **Errors while you type**: every syntax error, with the messages of the Furca compiler, and names, types and modules that are not declared.
- **Outline**, breadcrumbs and *Go to Symbol in Editor*.
- **Go to definition** and **hover** for names, types, imports, module paths, enum cases, handlers, labels and members (`x.name`), in the file and in the modules of the workspace that it imports. A hover shows the declaration, the inferred type of a variable, and the documentation of the declaration: its [documentation comments](https://github.com/FurcaOS/toolchain/blob/main/docc/README.md), `///` or `/** … */`, or else the `//` lines above it. Tags such as `@param` and `@return` are shown as titles and lists.
- **Completion** of keywords, names in scope, members after `.`, module paths, and the names that a module exports.
- **Compiler diagnostics on save**, such as type errors. This is off until you name a compiler (see below).

## Building

You need Node.js 22.18 or later; the tests are TypeScript that Node.js runs directly.

```sh
cd editors/vscode
npm ci
npm test            # checks the types, builds dist/ and runs the tests
npm run package     # writes furca.vsix
```

To try it without installing it, open an Extension Development Host:

```sh
npm run build
code --extensionDevelopmentPath="$PWD" ../..
```

## Installing locally

```sh
code --install-extension furca.vsix
```

Or choose *Install from VSIX…* in the menu of the Extensions view. `code --uninstall-extension furca.furca` removes it.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| `furca.compiler.path` | empty | the script that runs the compiler; empty turns the compiler off |
| `furca.compiler.arguments` | `[]` | arguments before the file name |
| `furca.compiler.target` | `os` | `js`, `rust`, `fpga` or `os`, which decides the integer literals that fit |
| `furca.compiler.importPaths` | `[]` | directories with the compiled objects of imported modules (`-I`) |
| `furca.compiler.emulator` | empty | `furca-emu`, passed as `FURCA_EMU`; empty lets the script find it |
| `furca.compiler.timeout` | `120` | seconds after which a run is stopped |
| `furca.trace.server` | `off` | traces the messages to the language server |

`${workspaceFolder}`, `~` and paths relative to the workspace folder work in the paths. For example, with the compiler in this repository, after `compile/bootstrap.sh`:

```json
{
    "furca.compiler.path": "compile/furca-compile",
    "furca.compiler.importPaths": ["compile/build/bootstrap/a"]
}
```

With the stage-0 seed, use `"furca.compiler.path": "seed/furca"` and `"furca.compiler.arguments": ["compile"]`.

The command *Furca: Restart Language Server* starts the server again.

## Limits

- The compiler has no mode that only checks, so a run on save compiles the file, into a temporary directory that is removed. It takes about 0.1 s for a small file, 5 s for 300 lines with many imports, and 40 s for the 2200 lines of `check_expr.furca`. One file compiles at a time, and an edit stops its run.
- The compiler reads imported modules as objects (`.o`), not as source. When one is missing, only that is reported; when one is out of date, so are the errors. A file with syntax errors is not compiled.
- The compiler needs a Unix shell and refuses paths with spaces or `#`. Its failures go to the output channel *Furca*.
- The compiler's messages disappear when you edit the file, because their positions no longer hold.
- The server finds the module `a.b.c` in a file `…/a/b/c.furca` of the workspace, and takes the one closest to the importing file when several fit. It skips hidden directories, `node_modules`, `build` and `dist`. An import that it does not find is no error, because the module may exist only as an object.
- Members are found through declared types and simple inference. Where the type of a value is not known, such as the parameter of a lambda without a type or an `Any` that an `if x is T` narrows, there is no hover, definition or completion after the dot.
- There is no find references, rename or formatting.

## Source

| Path | Content |
|---|---|
| `syntaxes/`, `language-configuration.json` | highlighting and editing |
| `src/extension.ts` | the client |
| `src/server/lexer.ts`, `parser.ts` | port of the compiler's lexer and parser (`compile/furca/compile/lex*.furca`, `parse*.furca`) |
| `src/server/resolver.ts` | scopes and names of one module, after `resolve.furca` |
| `src/server/types.ts`, `workspace.ts` | names and types across modules |
| `src/server/features.ts`, `compiler.ts`, `server.ts` | the answers to the editor |

When the language changes, change the lexer, the parser and the grammar with it. The tests compare the errors with those of the compiler for each case in `compile/tests/errors`, and require that no other `.furca` file of the repository has any.
