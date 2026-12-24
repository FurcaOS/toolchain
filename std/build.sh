#!/bin/sh
# Builds the standard library (standard-library spec): assembles uFork's
# library in std/ufork/ and compiles the Furca modules std/*.furca.
#
#   std/build.sh [--target js|rust|fpga|os] [--profile debug|release]
#       [--output DIR]
#
# The default is the target os with the profile debug. The objects go to
# std/build/TARGET-PROFILE/, or to DIR: the module std.list becomes
# std/list.o there, and https://ufork.org/lib/list.asm becomes
# https/ufork.org/lib/list.asm.o. A program that uses the library is
# compiled with -I and linked with `search` of this directory.
#
# Only what changed is built again: each object is newer than its source,
# than the objects of the modules that it imports and than the tools.
# An assembly module with a number that does not fit a fixnum of the target,
# such as an emoji for fpga, is named and left out: programs for that target
# cannot use it.
#
# At most $JOBS modules are built at once (by default the number of
# processors, at most 6). FURCA_COMPILER, FURCA_ASSEMBLER and FURCA_EMU
# name the tools, as for compile/furca-compile and compile/furca-assemble.
#
# Exit status: 0 when every module was built, 1 when a module has errors,
# 2 for a usage error or when a tool is missing.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
target=os
profile=debug
output=
usage() {
    echo "usage: build.sh [--target js|rust|fpga|os] [--profile debug|release] [--output DIR]" >&2
    exit 2
}
while [ $# -gt 0 ]; do
    case "$1" in
        --target) [ $# -ge 2 ] || usage; target=$2; shift 2 ;;
        --profile) [ $# -ge 2 ] || usage; profile=$2; shift 2 ;;
        --output) [ $# -ge 2 ] || usage; output=$2; shift 2 ;;
        *) usage ;;
    esac
done
case "$target" in js | rust | fpga | os) ;; *) usage ;; esac
case "$profile" in debug | release) ;; *) usage ;; esac
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
[ "$JOBS" -le 6 ] || JOBS=6
FURCA_COMPILER=${FURCA_COMPILER:-$root/compile/build/furca-compile.elf}
FURCA_ASSEMBLER=${FURCA_ASSEMBLER:-$root/compile/build/furca-assemble.elf}
export FURCA_COMPILER FURCA_ASSEMBLER
for image in "$FURCA_COMPILER" "$FURCA_ASSEMBLER"; do
    [ -f "$image" ] || { echo "std/build.sh: no image $image; run compile/bootstrap.sh" >&2; exit 2; }
done

build=${output:-$here/build/$target-$profile}
mkdir -p "$build"
build=$(cd "$build" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/furca-std.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

# up_to_date OBJECT SOURCE IMAGE [OBJECT...]: whether OBJECT is newer than
# all the others.
up_to_date() {
    object=$1
    shift
    [ -f "$object" ] || return 1
    for other in "$@"; do
        [ -z "$(find "$other" -newer "$object" 2>/dev/null)" ] || return 1
    done
}

# run NAME COMMAND...: runs COMMAND, keeping what it prints and whether it
# failed under NAME.
run() {
    name=$1
    shift
    "$@" > "$scratch/$name.log" 2>&1 || echo "$name" >> "$scratch/failed"
}

# assemble FILE: assembles one module of std/ufork/. When all its errors are
# numbers that do not fit the target, the module goes to the list `unfit`.
assemble() {
    status=0
    compile/furca-assemble "std/ufork/$1" --module "https://ufork.org/lib/$1" --target "$target" \
        --profile "$profile" --output "$build" > "$scratch/errors.$name" 2>&1 || status=$?
    if [ $status -eq 1 ] && grep -q ': error: ' "$scratch/errors.$name" &&
        ! grep ': error: ' "$scratch/errors.$name" | grep -qv 'does not fit a fixnum of the target'; then
        rm -f "$build/https/ufork.org/lib/$1.o"
        echo "$1" >> "$scratch/unfit"
        return 0
    fi
    cat "$scratch/errors.$name"
    return $status
}

# finish: waits for the running jobs; stops when one failed.
finish() {
    wait
    if [ -f "$scratch/failed" ]; then
        while read -r name; do cat "$scratch/$name.log" >&2; done < "$scratch/failed"
        exit 1
    fi
}

running=0
built=0
# start NAME COMMAND...: runs COMMAND beside at most JOBS - 1 others.
start() {
    if [ $running -ge "$JOBS" ]; then
        wait
        running=0
    fi
    run "$@" &
    running=$((running + 1))
    built=$((built + 1))
}

cd "$root"
assembly=$(cd std/ufork && find . -name '*.asm' | sed 's,^\./,,' | LC_ALL=C sort)
for file in $assembly; do
    up_to_date "$build/https/ufork.org/lib/$file.o" "std/ufork/$file" "$FURCA_ASSEMBLER" && continue
    start "$(echo "$file" | tr / _)" assemble "$file"
done
finish
if [ -f "$scratch/unfit" ]; then
    built=$((built - $(wc -l < "$scratch/unfit")))
    LC_ALL=C sort "$scratch/unfit" | while read -r file; do
        echo "std: left out $file, which has a number that does not fit $target"
    done
fi
running=0

# The Furca modules by the depth of their imports of one another.
for source in std/*.furca; do
    [ -f "$source" ] || continue
    name=$(basename "$source" .furca)
    echo "$name $(grep -o '} from std\.[a-z0-9_.]*\|^import std\.[a-z0-9_]*' "$source" | sed 's/.*std\.//' | tr '\n' ' ')"
done > "$scratch/imports"
while [ -s "$scratch/imports" ]; do
    # Those whose imports are all done; a cycle is left to the compiler.
    awk 'NR == FNR { left[$1] = 1; next }
         { ready = 1; for (i = 2; i <= NF; i++) if ($i in left) ready = 0; if (ready) print }' \
        "$scratch/imports" "$scratch/imports" > "$scratch/ready"
    [ -s "$scratch/ready" ] || cp "$scratch/imports" "$scratch/ready"
    while read -r name imports; do
        objects=
        for i in $imports; do objects="$objects $build/std/$i.o"; done
        # shellcheck disable=SC2086 # the objects are words
        up_to_date "$build/std/$name.o" "std/$name.furca" "$FURCA_COMPILER" $objects && continue
        start "$name" compile/furca-compile "std/$name.furca" --module "std.$name" --target "$target" \
            --profile "$profile" --output "$build/std" -I "$build"
    done < "$scratch/ready"
    finish
    running=0
    awk 'NR == FNR { ready[$1] = 1; next } !($1 in ready)' "$scratch/ready" "$scratch/imports" > "$scratch/left"
    mv "$scratch/left" "$scratch/imports"
done
echo "std: built $built modules for $target, $profile, in ${build#"$root"/}"
