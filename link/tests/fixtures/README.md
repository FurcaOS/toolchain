# Objects and images of the linker's tests

The objects that the test programs in `tests/lib` read, and in `images/` the images that the Furca linker must write from them. Many of the objects are invalid on purpose: cycles, wrong types, undefined and duplicate symbols, relocations out of range. The compiler cannot write those, so the files are kept as they are.

They were written by the tests of the compiler and linker in Swift, `LinkFixtureTests.swift` on the branch `swift-compiler`, which also describes each case. The same tests wrote the `.expected` files of `elf_test`, `collect_test`, `symbols_test`, `gc_test`, `layout_test`, `check_test` and `image_test`.
