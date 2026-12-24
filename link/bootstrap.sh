#!/bin/sh
# Builds the Furca linker and checks it against itself:
#   1. stage 0, the compiler and linker images in seed/, compiles the
#      linker's modules for os into link/build/bootstrap and links them
#      into stage 1;
#   2. stage 1, run in furca-emu through link/furca-link, links the same
#      objects into stage 2;
#   3. stage 1 and stage 2 must be the same, byte for byte. When a change to
#      the linker changes what it writes, stage 1, written by the linker in
#      seed/, differs; then stage 2 links stage 3, which must equal stage 2.
# Then stage 2 becomes link/build/furca-link.elf, the image that
# link/furca-link runs by default. When the last two stages differ, the
# script prints the first offset that differs and the part of the image it
# lies in, and exits with status 1.
#
#   link/bootstrap.sh [--release]
#
# --release compiles and links with the profile release, without symbols.
# FURCA and FURCA_EMU name the tools, as for link/run-tests.sh.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
export FURCA="${FURCA:-$root/seed/furca}"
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
    furca.link.url furca.link.collect furca.link.array furca.link.symbols furca.link.tags furca.link.gc furca.link.patch furca.link.reloc
    furca.link.layout furca.link.debug furca.link.check furca.link.image furca.link.mapfile furca.link.dynamic
    furca.link.shared furca.link.linker furca.link.main"

echo "bootstrap: compiling the linker"
for module in $modules; do echo "$here $module"; done | "$root/seed/compile-all" "$build" --profile "$profile"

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

# stage N: links stage N with stage N - 1.
stage() {
    echo "bootstrap: linking stage $1 with stage $(($1 - 1))"
    request "stage$1.elf" "stage$1.map" > "$build/stage$1.request"
    started=$(date +%s)
    FURCA_LINK_OPTIONS="--stats ${FURCA_LINK_OPTIONS:-}" \
        "$here/furca-link" --linker "$build/stage$(($1 - 1)).elf" --fs "$build" "$build/stage$1.request"
    echo "bootstrap: stage $(($1 - 1)) linked stage $1 in $(($(date +%s) - started)) s"
}

echo "bootstrap: linking stage 1 with stage 0"
request stage1.elf > "$build/stage1.request"
(cd "$build" && "$FURCA" link stage1.request)
stage 2
last=2
if ! cmp -s "$build/stage1.elf" "$build/stage2.elf"; then
    echo "bootstrap: the linker in seed/ writes another image"
    stage 3
    last=3
fi
one=$build/stage$((last - 1)).elf
two=$build/stage$last.elf
if cmp -s "$one" "$two"; then
    cp "$two" "$here/build/furca-link.elf"
    size=$(wc -c < "$two" | tr -d ' ')
    echo "bootstrap: stage $((last - 1)) and stage $last are the same $size bytes; link/build/furca-link.elf is stage $last"
    exit 0
fi

# The first offset that differs, counted from 0, and the part it lies in.
first=$(cmp "$one" "$two" 2>&1 | awk '/differ/ { sub(/,$/, "", $5); print $5 - 1; exit }
                                                              /EOF/ { print "end"; exit }')
if [ "$first" = end ]; then
    echo "bootstrap: stage $((last - 1)) and stage $last differ in length" >&2
    ls -l "$one" "$two" >&2
    exit 1
fi
# The section that holds the offset, from its section headers
# (ELFCLASS64, little-endian), with the quad for .rom.
part=$(od -An -v -tu1 "$one" | awk -v at="$first" '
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
echo "bootstrap: stage $((last - 1)) and stage $last differ from byte $first, in $part" >&2
exit 1
