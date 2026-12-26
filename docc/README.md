# furca-docc

`furca-docc` writes the documentation comments of Furca modules as HTML pages. It is a program of its own, written in Furca: the compiler and the assembler treat documentation comments as any other comment.

## Using it

You need the release build of `furca-emu` (`emu/`). Build the program once, then name the modules:

```sh
docc/build.sh
docc/furca-docc std/*.furca --output doc
```

Open `doc/index.html` in a browser. With `FURCA_COMPILE_OPTIONS="--jit on"` and `FURCA_LINK_OPTIONS="--jit on"` in the environment, the build takes seconds instead of minutes.

| Option | Meaning |
|---|---|
| `--root DIR` | The name of a module is its path below this directory: `std/list.furca` is `std.list`. By default the current directory. |
| `--output DIR` | Where the pages go, by default `doc`. It is created when missing. |
| `--private` | Also show what a module does not export, `boot`, `test`, and the fields of actors and mixins. |
| `--docc IMAGE` | The program to run, by default `docc/build/furca-docc.elf`. |

The exit status is 0 when the pages were written, 1 when a module has errors or a file cannot be read or written, and 2 for a wrong command line. After an error, no page is written.

`furca-docc` does not delete old pages. To drop those of modules that no longer exist, remove the output directory first.

## Writing documentation comments

There are two forms:

````furca
/// The area of a rectangle.
///
/// Both sides are at least `0`.
export fn area(width: Fixnum, height: Fixnum) -> Fixnum = width * height

/**
 * A point in the plane:
 *
 * ```
 * let p = Point(1, 2)
 * ```
 */
export record Point(x: Fixnum, y: Fixnum) {
    /// The sum of two points.
    fn plus(other: Point) -> Point = Point(x + other.x, y + other.y)
}
````

Dividers such as `////////` and `/*******/` are ordinary comments, and so is `/**/`.

A documentation comment stands before a declaration and is the first thing on its line. It can document:

- a constant, type alias, function, record, enum, protocol, projection, mixin, actor, `boot` or `test` at the top of a module, before its `export`;
- a method, `case`, handler, event, or field with `let` or `var` in one of these. A comment before `case Left, Right` documents both cases.

Several comments before one declaration belong together. Everywhere else, for example before an import, a statement, a local function or a parameter, `furca-docc` reports an error. Use `//` there.

### Text

The text is a subset of Markdown: paragraphs, `#` headings, lists with `-`, `*` or numbers, code between ` ``` ` lines, `` `code` ``, `*emphasis*`, `**strong emphasis**` and `[links](https://ufork.org)`. Lists do not nest. Everything else, HTML included, is shown as written. Links lead to `http:`, `https:` and `mailto:` addresses, to relative paths and to `#` anchors.

In a block, the asterisks at the start of the lines are left out. A block without them loses the indentation that its lines have in common.

### Tags

A tag starts a line, and its text goes on up to the next tag. The text may be Markdown over several lines.

```furca
/// Divides two numbers.
///
/// @param a the number that is divided
/// @param b what it is divided by, not `0`
/// @return the quotient, without its fraction
/// @see remainder
/// @since 1.0
export fn quotient(a: Fixnum, b: Fixnum) -> Fixnum = a / b
```

| Tag | Text |
|---|---|
| `@param` | The name of a parameter, then its description. For a type parameter, write `<T>`. |
| `@return` | What a function or handler returns. |
| `@see` | Where to read more: the name of a declaration or module, or any text. |
| `@since` | The version that introduced the declaration. |
| `@deprecated` | Why not to use it any more, and what to use instead. The page shows this first; the text may be missing. |
| `@author` | Who wrote it. |
| `@version` | Its version. |

Every tag may stand before every declaration and more than once. A name after `@see` becomes a link when the pages of the same run show it. `furca-docc` looks for it in the declaration itself, in those around it and in the module, then as a full name such as `std.list.reverse`.

`furca-docc` does not compare the names after `@param` with the signature. Tags without a text, except `@deprecated`, are left out. Unknown tags, and tags inside a line or in code between ` ``` ` lines, are shown as written.

## Tests

```sh
docc/run-tests.sh
```

The comment at the top of the script describes the tests. After an intended change of the pages or the messages, `FURCA_UPDATE_EXPECTED=1 docc/run-tests.sh` writes the expected files again; review them with `git diff`. The [extension for Visual Studio Code](../editors/vscode/README.md) shows the same comments in its hovers, and its tests read the examples in `tests/text/` too.
