#!/bin/sh
# The DWARF in images and shared objects (furca-linker and
# furca-shared-object-linking specs): compiles the examples of link/tests
# with compile/furca-compile, with and without DWARF, links them with the
# Furca linker built from link/, and checks that
#   - LLVM's tools read every debug image and library (verify_dwarf.sh);
#   - an image or library with DWARF has the other sections of the one
#     without it, the build id in its notes included;
#   - it runs in furca-emu and prints the same;
#   - release files have no DWARF;
#   - a dropped function has tombstones in place of its addresses;
#   - modules with and without DWARF link into one image;
#   - a library names its tag blocks and gives tags as positions;
#   - an absolute input path gives the same object as a relative one.
#
#   dwarf_link.sh IMAGE BUILD
#
# IMAGE is the compiler image; BUILD a directory for the outputs. FURCA and
# FURCA_EMU name the tools as for run-tests.sh. Exits 1 when a check fails.
set -eu

[ $# -eq 2 ] || { echo "usage: dwarf_link.sh IMAGE BUILD" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
image=$1
build=$2
FURCA=${FURCA:-$root/compiler/.build/debug/furca}
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
tools=${LLVM_BIN:-}
for file in $(command -v llvm-dwarfdump || true) /opt/homebrew/opt/llvm/bin/llvm-dwarfdump \
    /usr/local/opt/llvm/bin/llvm-dwarfdump /usr/lib/llvm-*/bin/llvm-dwarfdump; do
    [ -n "$tools" ] || [ ! -x "$file" ] || tools=$(dirname "$file")
done
[ -n "$tools" ] || { echo "dwarf_link: LLVM not found; install it or set LLVM_BIN" >&2; exit 2; }
export LLVM_BIN="$tools"
rm -rf "$build"
mkdir -p "$build"

failures=0
fail() {
    echo "FAIL $*"
    failures=$((failures + 1))
}

# The linker, compiled and linked by stage 0.
linker=$build/linker
mkdir -p "$linker"
for module in $(awk '$1 == "link" { print $2 }' "$here/tests/corpus.txt"); do
    path=$(echo "$module" | tr . /)
    (cd "$root/link" && "$FURCA" compile "$path.furca" --target os --module "$module" \
        --output "$linker/$(dirname "$path")" -I "$linker")
done
printf 'output %s\nkind image\ntarget os\nroot furca.link.main\nsearch %s\ndevices 3 4 103\n' \
    "$linker/link.elf" "$linker" > "$linker/link.request"
"$FURCA" link "$linker/link.request"

# compile_tree DIR TARGET MODULES [OPTION...]: compiles MODULES into DIR.
compile_tree() {
    objects=$build/$1
    target=$2
    modules=$3
    shift 3
    for module in $modules; do
        case "$module" in ufork.*) dir=$root/link ;; *) dir=$root/link/tests ;; esac
        path=$(echo "$module" | tr . /)
        (cd "$dir" && "$here/furca-compile" --compiler "$image" "$path.furca" --target "$target" --module "$module" \
            --output "$objects/$(dirname "$path")" -I "$objects" "$@") || {
            echo "$module for $target" >> "$build/failed.txt"
        }
    done
}

# The trees are independent of each other.
all="ufork.dev examples.hello examples.fib examples.program examples.await examples.deep examples.cell examples.cell_user"
compile_tree dwarf os "$all" &
compile_tree plain os "$all" --no-dwarf &
compile_tree release os "ufork.dev examples.hello examples.cell examples.cell_user" --profile release &
compile_tree dwarf-js js "ufork.dev examples.hello" &
compile_tree plain-js js "ufork.dev examples.hello" --no-dwarf &
{
    compile_tree dwarf-fpga fpga "ufork.dev examples.hello"
    compile_tree plain-fpga fpga "ufork.dev examples.hello" --no-dwarf
} &
wait
[ ! -f "$build/failed.txt" ] || { echo "dwarf_link: compiling failed: $(cat "$build/failed.txt")" >&2; exit 1; }
# Everything but the cell library with DWARF.
cp -R "$build/dwarf" "$build/mixed"
cp "$build/plain/examples/cell.o" "$build/mixed/examples/cell.o"

# link TREE NAME LINE...: links with the Furca linker what the request
# lines say into TREE/NAME; searches TREE.
link() {
    in=$1
    name=$2
    shift 2
    {
        echo "output $in/$name"
        echo "search $in"
        for line in "$@"; do echo "$line"; done
    } > "$build/$in/$name.request"
    "$root/link/furca-link" --linker "$linker/link.elf" --fs "$build" "$build/$in/$name.request" ||
        fail "linking $in/$name"
}

for tree in dwarf plain; do
    link $tree hello.elf "kind image" "target os" "root examples.hello" "devices 0"
    link $tree program.elf "kind image" "target os" "root examples.program" "devices 0 1"
    link $tree await.elf "kind image" "target os" "root examples.await" "devices 0"
    link $tree deep.elf "kind image" "target os" "root examples.deep" "devices 0"
    link $tree cell_user.elf "kind image" "target os" "root examples.cell_user" "devices 0"
    link $tree-js hello.elf "kind image" "target js" "root examples.hello" "devices 0"
    link $tree-fpga hello.elf "kind image" "target fpga" "root examples.hello"
done
link mixed cell_user.elf "kind image" "target os" "root examples.cell_user" "devices 0"
link release hello.elf "kind image" "target os" "profile release" "root examples.hello" "devices 0"
for tree in dwarf plain release; do
    profile=debug
    [ $tree != release ] || profile=release
    link $tree examples.cell.so "kind library" "target os" "profile $profile" "module examples.cell"
    link $tree cell_user.dyn "kind program" "target os" "profile $profile" "root examples.cell_user" \
        "library $tree/examples.cell.so" "devices 0"
done
[ $failures -eq 0 ] || exit 1

files="hello.elf program.elf await.elf deep.elf cell_user.elf examples.cell.so cell_user.dyn"

# Generic readers.
(cd "$build" && "$here/tests/verify_dwarf.sh" $(for f in $files; do echo "dwarf/$f"; done) \
    dwarf-js/hello.elf dwarf-fpga/hello.elf mixed/cell_user.elf) || fail "verify_dwarf.sh"

# contents FILE [PATTERN]: the names and bytes of the sections of FILE,
# without the DWARF, the section names and those that match PATTERN.
contents() {
    "$tools/llvm-readelf" --section-headers --wide "$1" | sed -n 's/^ *\[ *[0-9]*\] \(\.[^ ]*\) .*/\1/p' |
        grep -v -E "^\.(debug_.*|shstrtab${2:+|$2})\$" | while read -r section; do
        echo "$section"
        "$tools/llvm-readelf" --hex-dump="$section" "$1" | sed 1,2d
    done
}

same() {
    contents "$build/$1" "${3:-}" > "$build/one.txt"
    contents "$build/$2" "${3:-}" > "$build/other.txt"
    [ -s "$build/one.txt" ] || fail "no sections in $1"
    cmp -s "$build/one.txt" "$build/other.txt" || fail "the sections of $1 and $2 differ"
}

for f in $files; do same "dwarf/$f" "plain/$f"; done
same dwarf-js/hello.elf plain-js/hello.elf
same dwarf-fpga/hello.elf plain-fpga/hello.elf
# The profile is in the target note, which the build id covers.
same dwarf/examples.cell.so release/examples.cell.so 'symtab|strtab|note.*'

for f in release/hello.elf release/examples.cell.so release/cell_user.dyn plain/hello.elf; do
    if "$tools/llvm-readelf" --section-headers "$build/$f" | grep -q '\.debug_'; then fail "$f has DWARF"; fi
done

# Running: as without DWARF, and hello as link/tests expects.
run() {
    file=$1
    shift
    status=0
    (cd "$build" && "$FURCA_EMU" run "$file" --deterministic --fail-on-abort "$@" < /dev/null) 2>&1 || status=$?
    echo "status $status"
}
for f in $files; do
    case $f in
        *.so) continue ;;
        program.elf) options="--quota 16777216,1048576,268435456" ;;
        *) options= ;;
    esac
    for tree in dwarf plain; do
        lib=
        [ $f != cell_user.dyn ] || lib="--lib-path $tree"
        # shellcheck disable=SC2086 # the options are words
        run $tree/$f $options $lib > "$build/$tree/$f.out"
    done
    cmp -s "$build/dwarf/$f.out" "$build/plain/$f.out" || fail "$f prints something else with DWARF"
done
{ cat "$root/link/tests/examples/hello.expected"; echo "status 0"; } | cmp -s - "$build/dwarf/hello.elf.out" ||
    fail "hello: $(cat "$build/dwarf/hello.elf.out")"
{ cat "$root/link/tests/shared/cell_user.run.expected"; echo "status 0"; } | cmp -s - "$build/dwarf/cell_user.dyn.out" ||
    fail "cell_user: $(cat "$build/dwarf/cell_user.dyn.out")"

# dump FILE: its entries. LLVM says that it has no registers for uFork.
dump() {
    "$tools/llvm-dwarfdump" --debug-info "$build/$1" 2> /dev/null
}

# entry FILE NAME: the entry with the DW_AT_name NAME, up to an empty line.
entry() {
    dump "$1" | awk -v name="(\"$2\")" 'BEGIN { RS = "" } index($0, "DW_AT_name\t" name) { print; exit }'
}

# Nothing calls `check` of examples.cell.
entry dwarf/cell_user.elf check > "$build/check.txt"
grep -q 'DW_AT_low_pc.*(0xffffffffffffffff\|DW_AT_low_pc.*dead code' "$build/check.txt" ||
    fail "check has no tombstone: $(cat "$build/check.txt")"
# `boot` and its continuation after an `await` are ranges.
entry dwarf/cell_user.elf boot | grep -q '\[0x0000' || fail "boot has no address"
entry mixed/cell_user.elf boot | grep -q '\[0x0000' || fail "boot has no address beside a module without DWARF"

# The interface type of the library's protocol, with its members.
dump dwarf/examples.cell.so | awk '
    /DW_TAG_interface_type/ { inside = 1; next }
    inside && /DW_TAG_(class|structure|subprogram|interface)_type/ { inside = 0 }
    inside' > "$build/cell.txt"
grep -q 'DW_AT_linkage_name.*"examples.cell::Cell#tags"' "$build/cell.txt" || fail "Cell has no linkage name"
tags=$(sed -n 's/.*DW_AT_unknown_3d04.*(\(.*\)).*/\1/p' "$build/cell.txt" | head -2 | tr '\n' ' ')
[ "$tags" = "0x0000000000000000 0x0000000000000001 " ] || fail "the tags of Cell are $tags"

# An absolute input path leaves no trace.
"$here/furca-compile" --compiler "$image" "$root/link/tests/examples/hello.furca" --target os --module examples.hello \
    --output "$build/absolute" -I "$build/dwarf"
cmp "$build/absolute/hello.o" "$build/dwarf/examples/hello.o" || fail "an absolute input path changes the object"

[ $failures -eq 0 ] || { echo "$failures checks failed"; exit 1; }
echo "$(echo $files | wc -w | tr -d ' ') files with DWARF, and those of 32 and 16 bits, are read, equal and run"
