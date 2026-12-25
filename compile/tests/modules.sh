#!/bin/sh
# The programs of tests/modules, whose modules use each other through their
# interfaces: compiles the modules with compile/furca-compile in both
# profiles, without and with --optimize, links them with `furca link`, runs
# the image in furca-emu and compares what it prints with the .expected
# file of the program. LLVM's tools read the debug images
# (verify_dwarf.sh). Last, tests/modules/wrong.furca must fail to compile
# with the messages of wrong.expected.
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

# compile_module PROFILE OUT MODULE [OPTION]: one module, into OUT.
compile_module() {
    profile=$1
    out=$2
    module=$3
    shift 3
    (cd "$here/tests/modules" && "$here/furca-compile" --compiler "$image" "$module.furca" --target os \
        --profile "$profile" --module "$module" --output "$out" -I "$out" "$@")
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

# variant PROFILE NAME [OPTION]: every program, in BUILD/PROFILE-NAME.
variant() {
    variant_profile=$1
    variant_out=$build/$1-$2
    shift 2
    mkdir -p "$variant_out"
    # Each module after those that it imports.
    for name in parts main values colors shapes uses hides; do
        compile_module "$variant_profile" "$variant_out" $name "$@" || return 1
    done
    for name in main values uses; do
        program "$variant_profile" "$variant_out" $name || return 1
    done
    if compile_module "$variant_profile" "$variant_out" wrong "$@" 2> "$variant_out/wrong.out"; then
        echo "wrong.furca compiles"
        return 1
    fi
    diff -u "$here/tests/modules/wrong.expected" "$variant_out/wrong.out"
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
echo "3 programs and 1 error case in 4 variants"
