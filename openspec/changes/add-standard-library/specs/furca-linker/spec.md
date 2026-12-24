## MODIFIED Requirements

### Requirement: Collecting objects
Starting from the object of the root module, the linker SHALL collect the object of each module that `.furca.imports` names, found as `a/b/c.o` for the module `a.b.c` in the `search` directories in order, recursively. Every object SHALL have the byte order, class and flags of the target. A cycle of imports SHALL be an error that names the cycle. For each import of a Furca module, the interface hash that the importer recorded SHALL equal the hash in the imported object's `.furca.interface`. A module imported by a src string that is a URL SHALL be collected in the same way. Its object is found under the URL with `://` replaced by `/` and `.o` added, so that `https://ufork.org/lib/dev.asm` is `https/ufork.org/lib/dev.asm.o`. Such a module has no interface, and no hash is compared. A src string that is no URL, or one with an empty part, a part `..` or a character other than letters, digits, `.`, `_`, `-` and `/` after `://`, SHALL be an error that names it. A missing object SHALL be an error that names the module, its importer and the path that was looked for. When the missing object is that of a module imported by its URL, it SHALL be an error only if a section that the image keeps refers to one of the module's symbols.

#### Scenario: Import by src string
- **WHEN** the root module imports `https://ufork.org/lib/list.asm`, and a search directory holds `https/ufork.org/lib/list.asm.o` and the objects that this one imports
- **THEN** the linker links them, and the image runs

#### Scenario: Import by src string without an object
- **WHEN** the `boot` of the root module uses a name that it imports from `https://ufork.org/lib/dev.asm`, and no search directory has its object
- **THEN** the linker reports that there is no object `https/ufork.org/lib/dev.asm.o` for `https://ufork.org/lib/dev.asm`, and writes nothing

#### Scenario: Missing object that nothing needs
- **WHEN** a program for `fpga` uses `len` of `https://ufork.org/lib/list.asm`, whose demo imports `https://ufork.org/lib/dev.asm`, and there is no object of `dev.asm` for `fpga`
- **THEN** the linker writes the image

#### Scenario: Src string that leaves the search directory
- **WHEN** a module imports `https://ufork.org/../../secret.asm`
- **THEN** the linker reports the string, and reads no file for it

#### Scenario: Object for another target
- **WHEN** one imported object was compiled for `js` and the target is `os`
- **THEN** the linker reports the object and both word formats

#### Scenario: Out-of-date importer
- **WHEN** `examples.cell` was recompiled with a changed interface after `examples.user` was compiled against it
- **THEN** the linker reports that `examples.user` is out of date with respect to `examples.cell`

#### Scenario: Import cycle
- **WHEN** `a` imports `b` and `b` imports `a`
- **THEN** the linker reports `import cycle: a -> b -> a`

### Requirement: Checks
Before writing, the linker SHALL check:
- the T field of every quad of a custom type is a type;
- each such quad has the fields of its type's arity;
- the data that instructions walk contain no cycles;
- each constant with a type in an import has that type;
- each name from a module in another language that an import gives a function type is an instruction;
- the image fits the ROM capacity of the request.

#### Scenario: Image too large
- **WHEN** the image needs 300 quads and the request says `rom 256`
- **THEN** the linker reports both sizes and writes nothing

#### Scenario: Procedure that is a number
- **WHEN** a module imports `{ timer_key: fn() -> Any }` from `"https://ufork.org/lib/dev.asm"`, and `boot` calls it
- **THEN** the linker reports that `timer_key` of `https://ufork.org/lib/dev.asm` is not code, and writes nothing
