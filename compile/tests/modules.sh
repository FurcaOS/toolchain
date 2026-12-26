#!/bin/sh
# The programs of tests/modules, whose modules use each other through their
# interfaces: compiles the modules with compile/furca-compile in both
# profiles, without and with --optimize, links them with `furca link`, runs
# the image in furca-emu and compares what it prints with the .expected
# file of the program. LLVM's tools read the debug images
# (verify_dwarf.sh). wrong.furca, wrong_operators.furca and
# wrong_numbers.furca must fail to compile with the messages of their
# .expected files, and the release IR of same_operators.furca must equal that
# of same_calls.furca. std/fixed.furca stands in for the module std.fixed of
# the standard library.
#
#   modules.sh IMAGE BUILD
#
# IMAGE is the compiler image; BUILD a directory for the outputs. FURCA and
# FURCA_EMU name the tools as for run-tests.sh. Exits 1 when a check fails.
set -eu

[ $# -eq 2 ] || { echo "usage: modules.sh IMAGE BUILD" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
image=$1
build=$2
FURCA=${FURCA:-$root/seed/furca}
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
rm -rf "$build"
mkdir -p "$build"

# compile_module PROFILE OUT MODULE [OPTION]: one module, into OUT or, for
# std.fixed, into OUT/std.
compile_module() {
    profile=$1
    out=$2
    module=$3
    shift 3
    path=$(echo "$module" | tr . /)
    (cd "$here/tests/modules" && "$here/furca-compile" --compiler "$image" "$path.furca" --target os \
        --profile "$profile" --module "$module" --output "$(dirname "$out/$path")" -I "$out" "$@")
}

# program PROFILE OUT ROOT: links, runs and checks the program ROOT.
program() {
    profile=$1
    out=$2
    root_module=$3
    {
        echo "output $out/$root_module.elf"
        echo "kind image"
        echo "target os"
        echo "profile $profile"
        echo "root $root_module"
        echo "search $out"
        echo "devices 0"
    } > "$out/$root_module.request"
    "$FURCA" link "$out/$root_module.request" || return 1
    status=0
    "$FURCA_EMU" run "$out/$root_module.elf" --deterministic --fail-on-abort < /dev/null \
        > "$out/$root_module.out" 2>&1 || status=$?
    [ $status -eq 0 ] || echo "exit status $status" >> "$out/$root_module.out"
    diff -u "$here/tests/modules/$root_module.expected" "$out/$root_module.out" || return 1
    [ "$profile" = release ] || "$here/tests/verify_dwarf.sh" "$out/$root_module.elf"
}

# fails PROFILE OUT MODULE [OPTION]: a module with errors.
fails() {
    if compile_module "$@" 2> "$2/$3.out"; then
        echo "$3.furca compiles"
        return 1
    fi
    diff -u "$here/tests/modules/$3.expected" "$2/$3.out"
}

# same_code PROFILE OUT [OPTION]: operators give the IR of the calls that
# they stand for. The IR for debugging also holds the places in the source.
same_code() {
    profile=$1
    out=$2
    shift 2
    for name in operators calls; do
        mkdir -p "$out/$name"
        (cd "$here/tests/modules" && "$here/furca-compile" --compiler "$image" same_$name.furca --target os \
            --profile "$profile" --module same --output "$out/$name" -I "$out" --emit-ir "$@") || return 1
    done
    cmp "$out/operators/same.ir.json" "$out/calls/same.ir.json"
}

# variant PROFILE NAME [OPTION]: every program, in BUILD/PROFILE-NAME.
variant() {
    variant_profile=$1
    variant_out=$build/$1-$2
    shift 2
    mkdir -p "$variant_out/std"
    # Each module after those that it imports.
    for name in parts main values colors shapes uses hides money operators amounts overloads offers defaults \
        std.fixed rates prices numbers lone_number; do
        compile_module "$variant_profile" "$variant_out" $name "$@" || return 1
    done
    for name in main values uses operators overloads defaults numbers lone_number; do
        program "$variant_profile" "$variant_out" $name || return 1
    done
    for name in wrong wrong_operators wrong_numbers; do
        fails "$variant_profile" "$variant_out" $name "$@" || return 1
    done
    [ "$variant_profile" = debug ] || same_code "$variant_profile" "$variant_out" "$@"
}

for profile in debug release; do
    for kind in plain optimized; do
        option=
        [ $kind = plain ] || option=--optimize
        # shellcheck disable=SC2086 # no option is no word
        (variant $profile $kind $option || echo "$profile, $kind" >> "$build/failed.txt") \
            > "$build/$profile-$kind.log" 2>&1 &
    done
done
wait
if [ -f "$build/failed.txt" ]; then
    cat "$build"/*.log
    echo "modules: failed: $(tr '\n' ';' < "$build/failed.txt")"
    exit 1
fi
echo "8 programs and 3 error cases in 4 variants"
