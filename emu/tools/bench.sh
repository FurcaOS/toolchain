#!/usr/bin/env bash
# Measures furca-emu on its main workload, the Furca toolchain: compiles
# three modules and links one program; and on two programs of emu/tools/bench
# whose actors work at the same time. Three runs each, or one if it takes
# longer than ten seconds.
#
#   emu/tools/bench.sh [EMULATOR [OPTION...]]
#
# EMULATOR is a furca-emu, by default the release build; the options, such
# as `--jit on`, are passed to it. Needs the bootstrapped toolchain
# (link/bootstrap.sh and compile/bootstrap.sh). Prints for each task the
# median time and the median CPU time of the emulator in seconds, the
# instructions, millions of them per second, and the statistics of the JIT
# compiler and its cache if they were active.
#
# FURCA_BENCH_CACHE=cold gives each run an empty directory for
# `--jit-cache`, and FURCA_BENCH_CACHE=warm one that an earlier run of the
# same task has filled; both need `--jit on`.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
emu=${1:-$root/emu/build/release/furca-emu}
[ $# -eq 0 ] || shift
cache=${FURCA_BENCH_CACHE:-}
case "$cache" in '' | cold | warm) ;; *) echo "FURCA_BENCH_CACHE is not cold or warm" >&2; exit 64 ;; esac
# Within the repository, so that the directory which furca-compile opens to
# the compiler is the repository and does not hold the cache.
work=$(mktemp -d "$root/emu/build/bench.XXXXXX")
cache_dir=$(mktemp -d)
trap 'rm -rf "$work" "$cache_dir"' EXIT

# The scripts of the toolchain take the emulator from FURCA_EMU, one word.
cat > "$work/emu" <<END
#!/bin/bash
TIMEFORMAT='cpu %U %S'
time "$emu" "\$@" --stats $* ${cache:+--jit-cache "$cache_dir/native"}
END
chmod +x "$work/emu"
export FURCA_EMU="$work/emu"

compile() {
    "$root/compile/furca-compile" "$root/$1" --target os --profile release \
        --output "$work" -I "$root/compile/build/bootstrap/a"
}

# Links the linker, from copies of its objects.
cp -R "$root/link/build/bootstrap/furca" "$root/link/build/bootstrap/ufork" "$work/"
sed 's/^output .*/output linked.elf/' "$root/link/build/bootstrap/stage1.request" > "$work/request"
link_linker() {
    "$root/link/furca-link" --fs "$work" "$work/request"
}

# Builds an actor program of emu/tools/bench, always with the interpreter.
build_actors() {
    FURCA_EMU=$emu "$root/compile/furca-compile" "$root/emu/tools/bench/$1.furca" --target os \
        --profile release --optimize --module "$1" --output "$work" -I "$root/link/build/bootstrap"
    printf '%s\n' "output $1.elf" "kind image" "target os" "profile release" "root $1" "search ." \
        "devices 0" > "$work/$1.request"
    FURCA_EMU=$emu "$root/link/furca-link" --fs "$work" "$work/$1.request"
}
run_actors() {
    "$FURCA_EMU" run "$work/$1.elf" --fail-on-abort --ram-max 67108864 \
        --quota 17179869184,67108864,4398046511104
}
build_actors actors
build_actors fib_actor

empty_cache() {
    rm -rf "$cache_dir/native"
    mkdir "$cache_dir/native"
}

# median FILE
median() {
    sort -n "$1" | awk '{ t[NR] = $1 } END { print t[int((NR + 1) / 2)] }'
}

# measure NAME COMMAND...
measure() {
    name=$1
    shift
    : > "$work/times"
    : > "$work/cpu"
    empty_cache
    [ "$cache" != warm ] || "$@" > /dev/null 2>&1
    for _ in 1 2 3; do
        [ "$cache" != cold ] || empty_cache
        # `time -p` writes `real S`; the emulator, its statistics.
        { time -p "$@" > /dev/null; } 2> "$work/log" || { cat "$work/log" >&2; exit 1; }
        awk '$1 == "real" { print $2 }' "$work/log" >> "$work/times"
        awk '$1 == "cpu" { s += $2 + $3 } END { print s }' "$work/log" >> "$work/cpu"
        # The time of a long run varies little.
        [ "$(awk '$1 == "real" { print ($2 > 10) }' "$work/log")" = 0 ] || break
    done
    awk -v name="$name" -v t="$(median "$work/times")" -v cpu="$(median "$work/cpu")" '
        / instructions, / && / steps, / { n = $4 }
        / native instructions, / { jit = sprintf("  %4.1f %% native, %d units, %d KB", 100 * $2 / n, $5, $8 / 1024) }
        / units loaded / { jit = jit sprintf(", %d units loaded, %d KB written", $2, $8 / 1024) }
        / cache not used: / { sub(/^furca-emu: /, ""); jit = jit ", " $0 }
        END { printf "%-14s %6.2f s  %6.3f s CPU  %11d instructions  %6.1f M/s%s\n", name, t, cpu, n, n / t / 1e6, jit }
    ' "$work/log"
}
measure "text.furca" compile link/furca/link/text.furca
measure "token.furca" compile compile/furca/compile/token.furca
measure "resolve.furca" compile compile/furca/compile/resolve.furca
measure "linker" link_linker
measure "actors" run_actors actors
measure "fib_actor" run_actors fib_actor
