# uFork's library

The 31 modules of [uFork](https://github.com/organix/uFork)'s `lib/`, unchanged, with its license. `COMMIT` names the commit they were copied from. The wrappers in `std/` give them types; `std/README.md` lists those.

Do not edit the modules here. When one has to change, change it in uFork and copy it again:

1. Check out the new commit of uFork and run `std/ufork/compare.sh UFORK`, which lists the modules that differ.
2. Copy them, and write the commit into `COMMIT`.
3. Make the reference texts again with `node std/ufork/reference.mjs UFORK`. They are the quads that uFork's own assembler makes, and `std/run-tests.sh` compares them with those of `compile/furca-assemble`.
4. Run `std/run-tests.sh`. It also compares `exports.txt` with the modules: every export needs a wrapper there, or the reason why it has none.
