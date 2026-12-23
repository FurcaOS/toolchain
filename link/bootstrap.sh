#!/bin/sh
# Builds the Furca linker and checks it against itself (design, "Stage 0 in
# Swift, and the fixed point"):
#   1. compile the linker's modules for os into link/build/bootstrap;
#   2. link stage 1 with the stage-0 linker, `furca link`;
#   3. run stage 1 in furca-emu, through link/furca-link, to link the same
#      objects into stage 2;
#   4. compare stage 1 with stage 2 byte for byte.
# When they are the same, stage 2 becomes link/build/furca-link.elf, the
# image that link/furca-link runs by default. On a difference the script
# prints the first offset that differs and the part of the image it lies
# in, and exits with status 1.
#
#   link/bootstrap.sh [--release]
#
# --release links both stages with the profile release, without symbols.
# FURCA and FURCA_EMU name the tools, as for link/run-tests.sh.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
FURCA=${FURCA:-$root/compiler/.build/debug/furca}
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
profile=debug
if [ "${1:-}" = --release ]; then
    profile=release
    shift
fi
[ $# -eq 0 ] || { echo "usage: bootstrap.sh [--release]" >&2; exit 64; }
for tool in "$FURCA" "$FURCA_EMU"; do
    [ -x "$tool" ] || { echo "bootstrap: $tool is not built" >&2; exit 2; }
done

build=$here/build/bootstrap
rm -rf "$build"
mkdir -p "$build"

# The modules in dependency order: ufork.dev from link/, then the linker.
modules="ufork.dev furca.link.text furca.link.map furca.link.bytes furca.link.sha256 furca.link.io
    furca.link.result furca.link.elf furca.link.objects furca.link.request furca.link.library
    furca.link.collect furca.link.array furca.link.symbols furca.link.tags furca.link.gc furca.link.patch furca.link.reloc
    furca.link.layout furca.link.debug furca.link.check furca.link.image furca.link.mapfile furca.link.dynamic
    furca.link.shared furca.link.linker furca.link.main"

echo "bootstrap: compiling the linker"
for module in $modules; do
    path=$(echo "$module" | tr . /)
    (cd "$here" && "$FURCA" compile "$path.furca" --target os --profile "$profile" --module "$module" \
        --output "$build/$(dirname "$path")" -I "$build") || {
        echo "bootstrap: compiling $module failed" >&2
        exit 1
    }
done

# request OUTPUT [MAP]: the link request of the linker, with paths
# relative to the build directory.
request() {
    echo "output $1"
    echo "kind image"
    echo "target os"
    echo "profile $profile"
    echo "root furca.link.main"
    echo "search ."
    echo "devices 3 4 103"
    [ $# -lt 2 ] || echo "map $2"
}

echo "bootstrap: linking stage 1 with furca link"
request stage1.elf > "$build/stage1.request"
(cd "$build" && "$FURCA" link stage1.request)

echo "bootstrap: linking stage 2 with stage 1"
request stage2.elf stage2.map > "$build/stage2.request"  # stage 0 writes no map
started=$(date +%s)
FURCA_LINK_OPTIONS="--stats ${FURCA_LINK_OPTIONS:-}" \
    "$here/furca-link" --linker "$build/stage1.elf" --fs "$build" "$build/stage2.request"
finished=$(date +%s)
echo "bootstrap: stage 1 linked stage 2 in $((finished - started)) s"

# Stage 0 writes no map, so only the images are compared.
if cmp -s "$build/stage1.elf" "$build/stage2.elf"; then
    cp "$build/stage2.elf" "$here/build/furca-link.elf"
    size=$(wc -c < "$build/stage2.elf" | tr -d ' ')
    echo "bootstrap: stage 1 and stage 2 are the same $size bytes; link/build/furca-link.elf is stage 2"
    exit 0
fi

# The first offset that differs, counted from 0, and the part it lies in.
first=$(cmp "$build/stage1.elf" "$build/stage2.elf" 2>&1 | awk '/differ/ { sub(/,$/, "", $5); print $5 - 1; exit }
                                                              /EOF/ { print "end"; exit }')
if [ "$first" = end ]; then
    echo "bootstrap: stage 1 and stage 2 differ in length" >&2
    ls -l "$build/stage1.elf" "$build/stage2.elf" >&2
    exit 1
fi
# The section of stage 1 that holds the offset, from its section headers
# (ELFCLASS64, little-endian), with the quad for .rom.
part=$(od -An -v -tu1 "$build/stage1.elf" | awk -v at="$first" '
    { for (i = 1; i <= NF; i++) b[n++] = $i }
    function le(o, k,    v, i) { v = 0; for (i = k - 1; i >= 0; i--) v = v * 256 + b[o + i]; return v }
    function str(o,    s) { s = ""; while (b[o] != 0) s = s sprintf("%c", b[o++]); return s }
    END {
        shoff = le(40, 8); shentsize = le(58, 2); shnum = le(60, 2); shstrndx = le(62, 2)
        names = le(shoff + shstrndx * shentsize + 24, 8)
        for (i = 1; i < shnum; i++) {
            h = shoff + i * shentsize
            offset = le(h + 24, 8); size = le(h + 32, 8)
            if (at >= offset && at < offset + size) {
                name = str(names + le(h, 4))
                if (name == ".rom") printf ".rom, quad %d\n", int((at - offset) / 32)
                else print name
                exit
            }
        }
        if (at < 64) print "the ELF header"
        else if (at < le(32, 8) + 2 * le(54, 2)) print "the program headers"
        else if (at >= shoff) print "the section headers"
        else print "padding between sections"
    }')
echo "bootstrap: stage 1 and stage 2 differ from byte $first, in $part" >&2
exit 1
