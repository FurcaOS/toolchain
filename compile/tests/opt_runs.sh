#!/bin/sh
# Runs the runnable programs of the corpus unoptimized and optimized
# (furca-ir-optimization spec, "Behaviour is preserved"): the examples of
# link/tests that link/tests/tests.txt runs. For each profile it compiles
# the corpus modules of link/tests with compile/furca-compile twice, once
# without and once with --optimize, links each program both ways with
# `furca link`, runs both images in furca-emu as link/run-tests.sh does,
# and compares what they print and how they end (but for the count of
# instructions that examples.program prints). It also compiles them with
# --optimize a second time, which must give the same objects. It prints a table of the
# instruction counts that --stats reports, and exits 1 when a pair of runs
# differs.
#
#   opt_runs.sh IMAGE BUILD
set -eu

[ $# -eq 2 ] || { echo "usage: opt_runs.sh IMAGE BUILD" >&2; exit 2; }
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

# The modules of link/ that the examples import, then the examples.
shared=$(awk '$1 == "link" && $2 == "ufork.dev" { print $2 }' "$here/tests/corpus.txt")
examples=$(awk '$1 == "link/tests" { print $2 }' "$here/tests/corpus.txt")
runs=$(grep '^run examples\.' "$root/link/tests/tests.txt" | sed 's/^run //')

differences=0
printf '%-10s %-24s %14s %14s\n' profile program plain optimized > "$build/stats.txt"
# compile_tree PROFILE VARIANT [OPTION]: compiles the modules into
# BUILD/PROFILE/VARIANT, in order.
compile_tree() {
    profile=$1
    objects=$build/$1/$2
    variant=$2
    shift 2
    for module in $shared $examples; do
        case "$module" in ufork.*) dir=$root/link ;; *) dir=$root/link/tests ;; esac
        path=$(echo "$module" | tr . /)
        (cd "$dir" && "$here/furca-compile" --compiler "$image" "$path.furca" --target os --profile "$profile" \
            --module "$module" --output "$objects/$(dirname "$path")" -I "$objects" "$@") || {
            echo "opt_runs: compiling $module ($profile, $variant) failed" >&2
            echo "$module" >> "$build/failed.txt"
            return
        }
    done
}
for profile in debug release; do
    compile_tree $profile plain &
    compile_tree $profile optimized --optimize &
    compile_tree $profile again --optimize &
done
wait
[ ! -f "$build/failed.txt" ] || exit 1
# Optimizing depends only on the input: a second compile is the same.
for profile in debug release; do
    diff -r "$build/$profile/optimized" "$build/$profile/again" >&2 || {
        echo "opt_runs: two optimized compiles differ ($profile)" >&2
        exit 1
    }
done

for profile in debug release; do
    echo "$runs" | while read -r module words; do
        keys=
        options=
        after=no
        for word in $words; do
            if [ $after = yes ]; then options="$options $word"
            elif [ "$word" = -- ]; then after=yes
            else keys="$keys $word"
            fi
        done
        path=$(echo "$module" | tr . /)
        for variant in plain optimized; do
            objects=$build/$profile/$variant
            {
                echo "output $objects/$path.elf"
                echo "kind image"
                echo "target os"
                echo "profile $profile"
                echo "root $module"
                echo "search $objects"
                echo "devices$keys"
            } > "$objects/$path.request"
            "$FURCA" link "$objects/$path.request"
            status=0
            # shellcheck disable=SC2086 # the options are words
            "$FURCA_EMU" run "$objects/$path.elf" --deterministic --fail-on-abort --stats $options \
                < /dev/null > "$objects/$path.out" 2>&1 || status=$?
            echo "exit status $status" >> "$objects/$path.out"
            # examples.program prints the clock's count of instructions
            # between two points, which optimizing may change. With the JIT
            # compiler --stats also reports the native instructions, and with
            # --jit-cache what an earlier run left in the cache.
            grep -v -e '^furca-emu: [0-9]* steps' -e '^furca-emu: [0-9]* native instructions' \
                -e '^furca-emu: [0-9]* units loaded from the cache' "$objects/$path.out" | {
                if [ "$module" = examples.program ]; then sed 's/ \. +[0-9]*)$/ . <instructions>)/'; else cat; fi
            } > "$objects/$path.printed" || true
            sed -n 's/^furca-emu: [0-9]* steps, \([0-9]*\) instructions.*/\1/p' "$objects/$path.out" \
                > "$objects/$path.count"
        done
        plain=$build/$profile/plain/$path
        optimized=$build/$profile/optimized/$path
        printf '%-10s %-24s %14s %14s\n' "$profile" "$module" "$(cat "$plain.count")" "$(cat "$optimized.count")" \
            >> "$build/stats.txt"
        if ! cmp -s "$plain.printed" "$optimized.printed"; then
            echo "DIFF $profile $module"
            diff "$plain.printed" "$optimized.printed" | head -10
            echo "$module" >> "$build/differences.txt"
        fi
    done
done
cat "$build/stats.txt"
[ -f "$build/differences.txt" ] && differences=$(wc -l < "$build/differences.txt" | tr -d ' ')
echo "$(echo "$runs" | wc -l | tr -d ' ') programs in 2 profiles: $differences differences"
[ "$differences" -eq 0 ]
