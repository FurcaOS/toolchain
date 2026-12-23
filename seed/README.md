# The seed

The Furca compiler (`compile/`) and the Furca linker (`link/`) are written in Furca, so building them takes a Furca compiler and linker. This directory holds both as images of an earlier build. They are stage 0 of the two bootstraps and of the tests.

| Path | Content |
|---|---|
| `furca-compile.elf.gz`, `furca-link.elf.gz` | the images of the compiler and the linker, release builds |
| `furca` | `furca compile` and `furca link`: runs the images in `furca-emu` |
| `compile-all`, `link-all` | compile modules and link images with stage 0, several at once |
| `update.sh` | replaces the images by those that the bootstraps built |

`furca` unpacks the images into `seed/build/` when it first needs them. You only need the release build of `furca-emu`.

## Origin

The first images come from the compiler and linker written in Swift, which the branch `swift-compiler` keeps. That compiler compiled the sources of `compile/` and `link/`, and the Furca compiler and linker then made the same objects and image of their own sources, byte for byte.

## Updating the images

The images need not follow every change: an older compiler builds the current one as long as it understands the source. Update them when

- the sources of `compile/` or `link/` start to use a language feature that the images do not know, or
- a change to the compiler or linker is meant to change what they write, since the tests compare their output with that of stage 0.

```sh
link/bootstrap.sh --release && compile/bootstrap.sh --release && seed/update.sh
```

Commit new images together with the change that needs them. If the change also alters diagnostics or the dumps in `compile/tests/golden`, write those again with `FURCA_UPDATE_GOLDEN=1 compile/run-tests.sh --slow` and review the difference.
