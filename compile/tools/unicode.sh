#!/bin/sh
# Writes compile/furca/compile/unicode.furca, the Unicode properties that
# the Furca compiler needs, with the Furca program tools/unicode.furca.
#
#   compile/tools/unicode.sh [OUTPUT]
#
# OUTPUT replaces compile/furca/compile/unicode.furca. The compiler must
# agree with the Swift compiler, which takes the properties from its
# standard library, so UNICODE_VERSION, by default 17.0.0, must be the
# version of Unicode of that library, and tools/unicode-apple.txt adds what
# Swift on macOS has beyond Unicode.
#
# The data files of the Unicode Character Database are read from
# compile/build/ucd/VERSION, and downloaded from unicode.org when they are
# not there. The program is compiled by compile/furca-compile and linked by
# link/furca-link, whose images compile/bootstrap.sh and link/bootstrap.sh
# make. FURCA_EMU names the emulator, as for those.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
[ $# -le 1 ] || { echo "usage: unicode.sh [OUTPUT]" >&2; exit 64; }
output=${1:-$here/furca/compile/unicode.furca}
version=${UNICODE_VERSION:-17.0.0}
data=$here/build/ucd/$version
build=$here/build/tools
rm -rf "$build"
mkdir -p "$build" "$data"

for file in extracted/DerivedGeneralCategory.txt emoji/emoji-data.txt DerivedCoreProperties.txt; do
    name=$(basename "$file")
    [ -f "$data/$name" ] && continue
    echo "unicode: downloading $file of Unicode $version" >&2
    curl -sSfL -o "$data/$name.part" "https://www.unicode.org/Public/$version/ucd/$file"
    mv "$data/$name.part" "$data/$name"
done

# compile ROOT MODULE...: compiles modules that do not import each other,
# at the same time.
compile() {
    from=$1
    shift
    for module in "$@"; do
        path=$(echo "$module" | tr . /)
        (cd "$from" && "$here/furca-compile" "$path.furca" --target os --profile release --module "$module" \
            --output "$build/$(dirname "$path")" -I "$build") || echo "$module" >> "$build/failed.txt" &
    done
    wait
    [ ! -f "$build/failed.txt" ] || { echo "unicode: compiling $(tr '\n' ' ' < "$build/failed.txt")failed" >&2; exit 1; }
}

compile "$root/link" ufork.dev furca.link.text furca.link.bytes furca.link.array
compile "$root/link" furca.link.io
compile "$here" tools.unicode
"$root/link/furca-link" --fs "$build" - <<END
output unicode.elf
kind image
target os
profile release
root tools.unicode
search .
devices 3 4 103
END

printf '%s\n' "version $version" \
    "marks build/ucd/$version/DerivedGeneralCategory.txt" \
    "emoji build/ucd/$version/emoji-data.txt" \
    "alphabetic build/ucd/$version/DerivedCoreProperties.txt" \
    "alphabetic tools/unicode-apple.txt" \
    end |
    "$FURCA_EMU" run "$build/unicode.elf" --fs "$here" --fail-on-abort --ram-max 67108864 \
        --quota 17179869184,67108864,4398046511104 > "$build/unicode.furca" || {
    status=$?
    cat "$build/unicode.furca" >&2
    exit $status
}
mv "$build/unicode.furca" "$output"
