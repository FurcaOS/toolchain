## 1. Emulator: host device slot

- [x] 1.1 Add a host device at key 11 that keeps a table of dynamic devices by key and routes events to proxies of the host device by their handle; a proxy that names no live dynamic device fails the request
- [x] 1.2 Test routing with a dynamic test device behind the host slot: a request through its proxy, a stale handle, and the proxy dropped by the collector

## 2. Emulator: sandboxed paths

- [x] 2.1 Implement path resolution for the file-system device: decode the blob as UTF-8, split into components, walk them with `openat` and `O_NOFOLLOW` from the first `--fs` directory, refuse `..` past the root, absolute paths outside every `--fs` directory, empty components and NUL
- [x] 2.2 Test a nested path, `..` inside and past the root, an absolute path inside and outside, and a symbolic link that points out

## 3. Emulator: file-system device requests

- [x] 3.1 Implement metadata requests (`fs_meta,path` → dict with `fs_size`, or `#?`) and file requests (`fs_file,path,create` → a file actor, a proxy of the host device), with the requestor replies `#t,value` and `#f,error`
- [x] 3.2 Implement file actor requests: read (size → blob from the blob device, `#nil` at the end), write (blob → `#?`), truncate (`#nil`), seek (`origin,offset` → `#t`/`#f`), failing a request that arrives while one runs; close the host file when the proxy is dropped
- [x] 3.3 Test each request, reading a file in pieces to its end, writing and reading back, a busy file actor, and the file closed after collection (every request completes within its event, so a file is never busy: the test checks that two queued requests run one after another)

## 4. Emulator: grants and --fs

- [x] 4.1 Add `--fs DIR` (repeatable; exit 64 for a missing directory) and install the host slot with the file-system device when it is given
- [x] 4.2 Grant key 103 as a host proxy when a program lists it and the device is served; fail the load naming the key otherwise
- [x] 4.3 Test the grant in a program's boot dictionary, the load error without `--fs`, and the options; update `docs/dev/emulator.md` §9.2 and §10.2

## 5. Stage 0: request and objects

- [x] 5.0 Add `link/ufork/dev.furca` (module `ufork.dev`) with the device keys of `dev.asm` as exported constants, and copies of `hello.furca`, `program.furca` and `fib.furca` in `link/tests/examples/` that import the keys from it
- [x] 5.1 Add the target `FurcaLink` to the compiler package, on `UForkELF` and `Crypto`, with a parser for the link request format and line-numbered errors
- [x] 5.2 Read objects with `ELFFile`: sections, symbols, relocations, groups, `.furca.imports`, `.furca.interface` and the module note
- [x] 5.3 Test the request parser (minimal request, unknown directive, missing directive) and reading the object of `link/tests/examples/hello.furca`

## 6. Stage 0: collecting and symbols

- [x] 6.1 Collect objects from the root module through `.furca.imports` with the `search` directories; check word format, cycles and interface hashes
- [x] 6.2 Resolve symbols, aliases and COMDAT groups, and place tag blocks as base §6 step 4
- [x] 6.3 Test collection of `program.furca` with `fib.furca`, a cycle, a stale importer, an undefined and a duplicate symbol, one copy of an atom, and tag placement after a fixed block

## 7. Stage 0: garbage collection, layout and relocation

- [x] 7.1 Keep the root's section and every section that kept relocations reach; drop the rest
- [x] 7.2 Lay out ROM (reserved quads, entry quad, depth-first post-order of imports, section order) and apply `R_UFORK_VALUE64`, `R_UFORK_TAG64` and `R_UFORK_ABS64` with range checks
- [x] 7.3 Test an unused function dropped, a constants-only module dropped, and the addresses of a two-module layout

## 8. Stage 0: checks, writing and the command

- [x] 8.1 Implement the checks of base §6 step 8 and the ROM capacity
- [x] 8.2 Write the image: `PT_LOAD`, `.rom`, `PT_NOTE` with the SHA-256 build id and `.note.furca`, `.symtab` in debug builds
- [x] 8.3 Add `furca link FILE|-` with exit statuses 0, 1 and 2, and refuse other targets and kinds with status 2
- [x] 8.4 Test the golden image of base §10.4 from the object of base §10.2, built in the test (the compiler's own translation of hello has 50 quads, as base §10.2 says it differs), link the compiled `link/tests/examples/hello.furca` with `link/ufork/dev.furca`, and test the release image without symbols

## 9. First runs of compiled Furca

- [x] 9.1 Link `link/tests/examples/hello.furca` with stage 0 and run it in `furca-emu`; fix the compiler until it prints `#hello`, each fix with a compiler test
- [x] 9.2 Link and run the copies of `program.furca` and `fib.furca` in `link/tests/examples/` (the timed Fibonacci); fix the compiler until it prints `fib(20)` = 6765 and a time
- [x] 9.3 Add a script `link/run-tests.sh` that compiles, stage-0 links and runs a test program and compares its output with a `.expected` file; register hello and fib with it

## 10. Linker library: text and maps

- [x] 10.1 Write `furca.link.text`: string comparison, equality, concatenation, decimal and hex formatting, splitting into lines and words
- [x] 10.2 Write `furca.link.map`: an AVL tree keyed by strings, generic in the value, with insert, lookup, update and in-order fold
- [x] 10.3 Test both through test programs, including 1000 inserts in random order and their in-order listing

## 11. Linker library: bytes

- [x] 11.1 Write `furca.link.bytes`: `Bytes` as a balanced tree of 32-bit chunks, built from a list of bytes, with reads of u8, u16, u32 and `Word64` in both byte orders, and sub-ranges
- [x] 11.2 Write an output builder: a list of 32-bit chunks with writes of u8 to u64 in both byte orders, padding, and the size so far
- [x] 11.3 Test reads at every alignment, both byte orders, and a round trip from builder to `Bytes`

## 12. Linker library: SHA-256

- [x] 12.1 Write `furca.link.sha256` over `Bytes` with 32-bit arithmetic in fixnums
- [x] 12.2 Test the empty string, `abc`, the 448-bit vector, 55 and 56 bytes, 1000 bytes across chunks, and a million `a` (`run-tests.sh --slow`); collect garbage inside long transactions in `furca-emu` so that the million fit. The build id of the golden image needs the file reader of 13.1 and is checked in 13.3

## 13. Linker edges: devices

- [x] 13.1 Write `furca.link.io`: read standard input up to the line `end` as text (the I/O device does not answer a read at the end of the input; stage 0 accepts `end` too), print lines, read a file through the file-system and blob devices into `Bytes`, write a builder to a file
- [x] 13.2 Write `furca.link.main` with `boot` that reads the request, reports errors and aborts with `#link_failed`, and writes nothing on error
- [x] 13.3 Test reading and writing a file of 10 000 bytes in the emulator, the build id of a stage-0 image (hello) read through the file-system device against its note, and the abort with `--fail-on-abort` giving exit status 4

## 14. Checkpoint: running time

- [x] 14.1 Measure reading all objects of the linker into `Bytes` in the emulator, with instruction counts and wall time
- [x] 14.2 If reading takes more than a minute, add a bulk read (`source` of the blob device, as the reference devices have) before continuing, and record the decision in `design.md`

## 15. Linker: reading objects and the request

- [x] 15.1 Write `furca.link.elf`: the ELF header, section headers, string tables, symbols, `Rela` relocations, groups and notes, for ELFCLASS32/64 and both byte orders
- [x] 15.2 Write `furca.link.objects` (the object model with module note, imports and interface) and `furca.link.request` (the request format of stage 0)
- [x] 15.3 Test reading the hello object, its symbols and relocations, against what stage 0 reads, and the request errors (the compiler's LinkFixtureTests writes the objects of `link/tests/fixtures` for 64-, 32- and 16-bit words and stage 0's dump of them, which `lib/elf_test` must print)

## 16. Linker: collecting and interfaces

- [x] 16.1 Write `furca.link.collect`: objects from the root through `.furca.imports` and the `search` directories, with word format, cycle and interface checks
- [x] 16.2 Test collection of the Fibonacci program, a cycle, an out-of-date importer and an object for another target (the cases of `fixtures/collect`, with stage 0's results from LinkFixtureTests)

## 17. Linker: symbols and tags

- [x] 17.1 Write `furca.link.symbols`: global definitions, aliases, duplicates, undefined symbols and COMDAT groups (with `furca.link.array`, a persistent array for the per-object tables)
- [x] 17.2 Write `furca.link.tags`: fixed blocks with overlap checks, then placed blocks by name
- [x] 17.3 Test undefined and duplicate symbols, one atom copy, and tag placement (`lib/symbols_test` against stage 0's output, written by `LinkFixtureTests` with the fixtures in `tests/fixtures/symbols`)

## 18. Linker: garbage collection

- [x] 18.1 Write `furca.link.gc`: the worklist from the root, with the referring section kept for the map
- [x] 18.2 Test an unused function, a constants-only module and a kept unused handler (`lib/gc_test` against stage 0's output, with a root without `boot` and a reference to a discarded copy; fixtures in `tests/fixtures/gc`)

## 19. Linker: layout and relocation

- [x] 19.1 Write `furca.link.layout`: reserved quads and entry quad for 16-, 32- and 64-bit words, post-order of modules, section order
- [x] 19.2 Write `furca.link.reloc`: the value, tag and plain relocations for each word width, with range checks
- [x] 19.3 Test layout addresses and each relocation type, including a tag out of range for 16-bit words (`lib/layout_test` against stage 0's layout of each word format, whose `LaidOut` takes the format; fixtures in `tests/fixtures/layout`)

## 20. Linker: checks

- [x] 20.1 Write `furca.link.check`: types of custom quads, arity, cycles in walked data, typed imported constants, ROM capacity
- [x] 20.2 Test each failing check (`lib/check_test` against stage 0's checks; `TestObject` now writes typed names; fixtures in `tests/fixtures/check`)

## 21. Linker: images

- [x] 21.1 Write `furca.link.image`: ELF header, `PT_LOAD`, `.rom`, notes with the build id, `.symtab` and `.strtab` in debug builds, `.shstrtab` and section headers, for all three word formats
- [x] 21.2 Write `furca.link.mapfile`: kept sections with address, size and referrer, dropped sections, tag blocks
- [x] 21.3 Test the golden image of base §10.4, a release image, the map of the Fibonacci program, and two runs giving the same bytes (`lib/image_test` through `furca.link.linker`, byte for byte against stage 0's `ImageWriter`, also for hello in 32- and 16-bit words; stage 0 writes the same map format in `LinkFixtureTests`)

## 22. Linker: end to end and agreement

- [x] 22.1 Add `link/furca-link`, the script that runs the linker image in `furca-emu` with `--fs`, `--fail-on-abort` and the quotas it needs (it appends `end` unless the request has it)
- [x] 22.2 Link hello and the Fibonacci program with the Furca linker, run them, and compare each image with stage 0's (the `agree` steps of `run-tests.sh`)
- [x] 22.3 Link 32-bit and 16-bit images of hello and compare them with the word formats of base §4.1 and §10.4 (the `image` steps, against stage 0's `LaidOut` and `ImageWriter` for those formats, plus a failing request)

## 23. Bootstrap

- [x] 23.1 Write `link/bootstrap.sh`: compile the linker, link stage 1 with `furca link`, link stage 2 with stage 1, compare; on a difference print the first offset and its section
- [x] 23.2 Run the bootstrap to a fixed point, fixing either linker until stage 1 and stage 2 are identical; record wall time and instruction count in `design.md` (identical without changes, in both profiles; 247 s and 4.32 × 10⁹ instructions once `furca-link` raised `--ram-max`; `furca-emu --stats` added to count them)

## 24. Shared objects: requests and libraries

- [x] 24.1 Accept `kind program|library` for `rust` and `os` and refuse `js` and `fpga`; read `library` inputs: `.dynsym`, `.furca.modules`, interfaces (`furca.link.library` reads `DT_SONAME`, `.furca.modules`, the exports of `.dynsym` and checks each `.furca.interface.<module>` against its hash; `unsupported` refuses `js` and `fpga`, `rom` for shared objects and `library` for images)
- [x] 24.2 Stop collection at modules of libraries; record `DT_NEEDED` and `.furca.needed`; check interface hashes against the library (`Loader.load_all` reads the libraries first and stops the walk at their modules; `collect_shared` checks formats, a module in two libraries, private modules and interface hashes, and lists the used libraries in the order of the imports)
- [x] 24.3 Test a stale interface, a module in two inputs, and the refusal of `fpga` (tests/shared: `stale`, `twice`, `fpga`, run by the new `shared` step of run-tests.sh)

## 25. Shared objects: symbols and relocations

- [x] 25.1 Make library symbols undefined dynamic symbols (absolute ones written directly), atom groups undefined `STT_UFORK_ATOM` symbols, tag references `R_UFORK_TAG*`; keep tag placement to the loader (`shared_table`: `Resolved.Import` and `Resolved.Atom`; a fixed tag block is relocated by the loader too, against its `SHN_ABS` symbol)
- [x] 25.2 Collect garbage from `boot` for programs and from all exports of the listed modules for libraries (`keep_exports`; a library of types and constants alone keeps nothing)
- [x] 25.3 Lay out from address 0, write relative relocations into `.relr.dyn` (encoded as addendum §7) and the rest into `.rela.dyn` (`furca.link.dynamic`: `lay_out_shared`, `encode_relr`; the checks of step 8 run on `loader_view`, the ROM as the loader places it at the base 16)
- [x] 25.4 Test a library keeping an unused export and dropping a private helper, and the RELR encoding of a few patterns (lib/shared_test: examples.cell keeps `swap` and drops `check`; six RELR patterns)

## 26. Shared objects: writing

- [x] 26.1 Write `furca.link.shared`: the two `PT_LOAD` segments, `PT_DYNAMIC` and `PT_NOTE`, `.dynamic`, `.dynsym`, `.dynstr`, `.furca.modules`, `.furca.needed`, the interfaces, notes, `.symtab` in debug builds (empty tables and their dynamic tags are left out, as §12 shows; `.hash` has one bucket)
- [x] 26.2 Test the golden program of addendum §12 and a library in both profiles differing only in `.symtab` and `.strtab` (lib/shared_test, for 64-bit words and, with the new fixtures/golden32, for 32-bit words; the profiles also differ in the target note and the build id, see the spec delta)

## 27. Shared objects: running

- [x] 27.1 Link the hello program as `kind program` and run it with `furca-emu run` (`shared hello`, `dynamic hello`)
- [x] 27.2 Link `examples.cell` as a library and its user as a program, and run them in operating-system mode with `--lib-path`; check the placed tags (`Cell.read` and `Cell.write` get 2^29 and 2^29 + 1)

## 28. CI

- [x] 28.1 Add a job that builds the compiler and `furca-emu`, runs `link/run-tests.sh` and `link/bootstrap.sh`, and keeps the stage images as artifacts
  - `.github/workflows/linker.yml`, on macOS and Linux (`swift:6.0-noble`), triggered by `link/`, `compiler/` and `emu/`; it uploads `stage1.elf` and `stage2.elf`.
- [x] 28.2 Add the Swift tests of `FurcaLink` and the compiler fixes to the compiler's CI
  - `swift test` already runs `FurcaLinkTests`; `compiler.yml` now also runs on changes to `link/tests/` (the fixtures `LinkFixtureTests` checks) and `link/ufork/`.

## 29. Documentation

- [x] 29.1 Write `link/README.md`: building, the request format, the scripts, the map
- [x] 29.2 Name the implementation in base §6 and addendum §9, and record any clarification the implementation needed there with a new draft
  - Base draft 1.4 (§6 "Implementations", two rows in §11); addendum draft 0.4 (§9 "Implementation", the profile differences, one row in §13.1).
