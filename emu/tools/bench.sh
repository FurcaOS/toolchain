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
# median time in seconds, the instructions, millions of them per second,
# and the statistics of the JIT compiler if it was active.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
emu=${1:-$root/emu/build/release/furca-emu}
[ $# -eq 0 ] || shift
work=$(cd "$(mktemp -d)" && pwd -P)  # the file-system device follows no links
trap 'rm -rf "$work"' EXIT

# The scripts of the toolchain take the emulator from FURCA_EMU, one word.
cat > "$work/emu" <<END
#!/bin/sh
exec "$emu" "\$@" --stats $*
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

# measure NAME COMMAND...
measure() {
    name=$1
    shift
    : > "$work/times"
    for _ in 1 2 3; do
        # `time -p` writes `real S`; the emulator, its statistics.
        { time -p "$@" > /dev/null; } 2> "$work/log" || { cat "$work/log" >&2; exit 1; }
        awk '$1 == "real" { print $2 }' "$work/log" >> "$work/times"
        # The time of a long run varies little.
        [ "$(awk '$1 == "real" { print ($2 > 10) }' "$work/log")" = 0 ] || break
    done
    median=$(sort -n "$work/times" | awk '{ t[NR] = $1 } END { print t[int((NR + 1) / 2)] }')
    awk -v name="$name" -v t="$median" '
        / instructions, / && / steps, / { n = $4 }
        / native instructions, / { jit = sprintf("  %4.1f %% native, %d units, %d KB", 100 * $2 / n, $5, $8 / 1024) }
        END { printf "%-14s %6.2f s  %11d instructions  %6.1f M/s%s\n", name, t, n, n / t / 1e6, jit }
    ' "$work/log"
}
measure "text.furca" compile link/furca/link/text.furca
measure "token.furca" compile compile/furca/compile/token.furca
measure "resolve.furca" compile compile/furca/compile/resolve.furca
measure "linker" link_linker
measure "actors" run_actors actors
measure "fib_actor" run_actors fib_actor
