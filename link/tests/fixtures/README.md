# Objects and images of the linker's tests

The objects that the test programs in `tests/lib` read, and in `images/` the images that the Furca linker must write from them. Many of the objects are invalid on purpose: cycles, wrong types, undefined and duplicate symbols, relocations out of range. The compiler cannot write those, so the files are kept as they are.

They were written by the tests of the compiler and linker in Swift, `LinkFixtureTests.swift` on the branch `swift-compiler`, which also describes each case. The same tests wrote the `.expected` files of `elf_test`, `collect_test`, `symbols_test`, `gc_test`, `layout_test`, `check_test` and `image_test`.

The objects in `url/` are different: the compiler and the assembler in Furca wrote them from the sources in `url/src`, for modules that are imported by their URL. `absent.furca` and `demo.asm` import a module that has no object. After a change of a source, in `url/`:

```sh
../../../../compile/furca-assemble src/num.asm --module https://example.org/lib/num.asm --target os --output .
../../../../compile/furca-compile src/main.furca --module main --target os --output .
```
