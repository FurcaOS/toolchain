#!/bin/sh
# Tests the standard library (standard-library spec).
#
#   std/run-tests.sh [NAME...]
#
# Builds the library for os with debug information (std/build.sh), then:
#
# - names: std/check-names.sh;
# - quads: the quads that compile/furca-assemble makes of each module in
#   std/ufork/ are those of uFork's assembler, in std/ufork/reference/;
# - targets: all modules build for js, rust, fpga and os with both profiles,
#   except those that tests/unfit.txt names for a target; two builds in
#   different directories are the same;
# - pay: a program that uses `length` links for every target; for os it
#   sends the length to the debug device, its image holds none of the other
#   functions of the library, and it runs at most 10 instructions more than
#   with the procedure of uFork's list.asm; the image of a program that only
#   adds numbers with a point holds nothing of std.text;
# - each program tests/NAME_test.furca, and ufork_tests, which runs the
#   tests that uFork's modules have for themselves. A program compares
#   values and prints `N passed, 0 failed` as its last line; when there is a
#   file tests/NAME_test.expected, all that it prints is compared with that.
#   Its standard input is tests/NAME_test.input, if there is one;
# - each program tests/NAME_aborts.furca, which shows the calls that abort:
#   it prints the reasons in tests/NAME_aborts.expected.
#
# With names, only those steps and programs run. JOBS programs are compiled
# and linked at once (by default the number of processors, at most 6).
# FURCA_COMPILER, FURCA_ASSEMBLER, FURCA_LINKER and FURCA_EMU name the tools;
# by default those that link/bootstrap.sh and compile/bootstrap.sh built.
# FURCA_TEST_OPTIONS adds options of furca-emu for the test programs, such as
# `--jit on`. Exit status 0 when all tests pass.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
[ "$JOBS" -le 6 ] || JOBS=6
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
# Every program gets the devices debug, clock, timer, I/O, blob and random.
devices="0 1 2 3 4 5"
# The lists of 100000 elements need more than the default quotas.
quota=268435456,16777216,4294967296

wanted=" $* "
# is_wanted NAME: whether the step or program NAME runs.
is_wanted() {
    [ "$wanted" = "  " ] || case "$wanted" in *" $1 "*) ;; *) return 1 ;; esac
}

passed=0
failed=0
ok() { echo "ok   $1"; passed=$((passed + 1)); }
fail() { echo "FAIL $1"; failed=$((failed + 1)); }

"$here/build.sh"
library=$here/build/os-debug
build=$here/build/tests
rm -rf "$build"
mkdir -p "$build"

# in_parallel COMMAND FILE...: runs `sh COMMAND.sh FILE` for each, at most
# JOBS at once. Paths in the repository have no spaces.
in_parallel() {
    command=$1
    shift
    printf '%s\n' "$@" | xargs -n 1 -P "$JOBS" sh "$build/$command.sh" || true
}

if is_wanted names; then
    if "$here/check-names.sh" > "$build/names.log"; then ok names; else fail names; fi
    cat "$build/names.log"
fi

if is_wanted quads; then
    cat > "$build/quads.sh" <<EOF
"$root/compile/furca-assemble" "$here/ufork/\$1" --module "https://ufork.org/lib/\$1" --target os \
    --output "$build/quads" --emit-quads > "$build/quads/\$(echo "\$1" | tr / _).log" 2>&1
EOF
    mkdir -p "$build/quads"
    # shellcheck disable=SC2046 # one word for each module
    in_parallel quads $(cd "$here/ufork" && find . -name '*.asm' | sed 's,^\./,,')
    if (cd "$here/ufork/reference" && find . -name '*.quads') | while read -r file; do
        diff -u "$here/ufork/reference/$file" "$build/quads/https/ufork.org/lib/${file%.quads}.asm.quads" || echo differs
    done > "$build/quads.diff" && [ ! -s "$build/quads.diff" ]; then
        ok "quads: $(find "$here/ufork/reference" -name '*.quads' | wc -l | tr -d ' ') modules"
    else
        fail quads
        head -50 "$build/quads.diff"
    fi
fi

# unfit TARGET: the modules that tests/unfit.txt names for TARGET.
unfit() { sed -n "s/^$1 //p" "$here/tests/unfit.txt"; }

if is_wanted targets || is_wanted pay; then
    for target in js rust fpga os; do
        for profile in debug release; do
            log=$build/$target-$profile.log
            if ! "$here/build.sh" --target $target --profile $profile > "$log" 2>&1; then
                fail "targets: $target, $profile"
                cat "$log"
            elif [ "$(sed -n 's/^std: left out \([^,]*\),.*/\1/p' "$log")" != "$(unfit $target)" ]; then
                fail "targets: $target, $profile: tests/unfit.txt names other modules"
                cat "$log"
            else
                ok "targets: $target, $profile"
            fi
        done
    done
fi

if is_wanted targets; then
    if "$here/build.sh" --output "$build/again" > "$build/again.log" 2>&1 &&
        "$here/build.sh" --output "$build/further/down/again" > "$build/again.log" 2>&1 &&
        diff -r "$build/again" "$build/further/down/again"; then
        ok "targets: two builds are the same"
    else
        fail "targets: two builds are the same"
        cat "$build/again.log"
    fi
fi

# pay_program NAME TARGET PROFILE: compiles and links tests/NAME.furca into
# build/tests/pay/TARGET-PROFILE/NAME.elf.
pay_program() {
    pay=$build/pay/$2-$3
    mkdir -p "$pay"
    (cd "$here/tests" && "$root/compile/furca-compile" "$1.furca" --module "$1" --target "$2" --profile "$3" \
        --output "$pay" -I "$here/build/$2-$3") &&
        printf '%s\n' "output tests/pay/$2-$3/$1.elf" "kind image" "target $2" "profile $3" "root $1" \
            "search tests/pay/$2-$3" "search $2-$3" "devices 0" > "$pay/$1.request" &&
        "$root/link/furca-link" --fs "$here/build" "$pay/$1.request"
}

# instructions NAME: the number of instructions that a program for os runs.
instructions() {
    "$FURCA_EMU" run "$build/pay/os-debug/$1.elf" --deterministic --stats < /dev/null 2>&1 |
        sed -n 's/.* steps, \([0-9]*\) instructions.*/\1/p'
}

if is_wanted pay; then
    linked=yes
    for target in js rust fpga os; do
        for profile in debug release; do
            pay_program pay_std $target $profile > "$build/pay.log" 2>&1 ||
                { linked=no; echo "$target, $profile:"; cat "$build/pay.log"; }
        done
    done
    pay_program pay_fixed os debug > "$build/pay.log" 2>&1 || { linked=no; cat "$build/pay.log"; }
    pay_program pay_direct os debug > "$build/pay.log" 2>&1 || { linked=no; cat "$build/pay.log"; }
    if [ $linked = yes ]; then ok "pay: links for all targets"; else fail "pay: links for all targets"; fi
    if [ $linked = yes ]; then
        printed=$("$FURCA_EMU" run "$build/pay/os-debug/pay_std.elf" --deterministic 2>&1 > /dev/null < /dev/null)
        if [ "$printed" = +3 ]; then ok "pay: the debug device shows +3"; else fail "pay: printed '$printed'"; fi
        kept=$("$FURCA_EMU" info "$build/pay/os-debug/pay_std.elf" | sed -n 's/.* \(std\.[a-z_]*::.*\)/\1/p')
        if [ "$kept" = "std.list::length" ]; then ok "pay: only length"; else fail "pay: the image holds $kept"; fi
        printed=$("$FURCA_EMU" run "$build/pay/os-debug/pay_fixed.elf" --deterministic 2>&1 > /dev/null < /dev/null)
        kept=$("$FURCA_EMU" info "$build/pay/os-debug/pay_fixed.elf")
        case $printed:$kept in
        +179900:*std.text*) fail "pay: a sum of numbers with a point holds std.text" ;;
        +179900:*std.fixed::*) ok "pay: a sum of numbers with a point holds nothing of std.text" ;;
        *) fail "pay: a sum of numbers with a point: printed '$printed', the image holds $kept" ;;
        esac
        through=$(instructions pay_std)
        directly=$(instructions pay_direct)
        if [ $((through - directly)) -le 10 ]; then
            ok "pay: $through instructions through std, $directly directly"
        else
            fail "pay: $through instructions through std, $directly directly"
        fi
    fi
fi

# The programs.
programs=
for file in "$here"/tests/*_test.furca "$here"/tests/*_aborts.furca "$here"/tests/ufork_tests.furca; do
    name=$(basename "$file" .furca)
    module=${name%_test}
    if is_wanted "$name" || is_wanted "${module%_aborts}"; then programs="$programs $name"; fi
done
if [ -n "$programs" ]; then
    cat > "$build/program.sh" <<EOF
cd "$here/tests"
if "$root/compile/furca-compile" "\$1.furca" --module "\$1" --target os --output "$build" \
        -I "$build" -I "$library" > "$build/\$1.log" 2>&1; then
    printf '%s\n' "output tests/\$1.elf" "kind image" "target os" "root \$1" "search tests" "search os-debug" \
        "devices $devices" > "$build/\$1.request"
    "$root/link/furca-link" --fs "$here/build" "$build/\$1.request" >> "$build/\$1.log" 2>&1
fi
EOF
    # shellcheck disable=SC2015 # a failure shows when the tests are linked
    (cd "$here/tests" && "$root/compile/furca-compile" check.furca --module check --target os --output "$build" \
        -I "$library") || exit 1
    # shellcheck disable=SC2086 # the programs are words
    in_parallel program $programs
fi
for name in $programs; do
    if [ ! -f "$build/$name.elf" ]; then
        fail "$name"
        cat "$build/$name.log"
        continue
    fi
    input=/dev/null
    [ -f "$here/tests/$name.input" ] && input=$here/tests/$name.input
    status=0
    aborted=0  # the exit status that --fail-on-abort gives, when it is expected
    case "$name" in *_aborts) aborted=4 ;; esac
    # shellcheck disable=SC2086 # the options are words
    "$FURCA_EMU" run "$build/$name.elf" --deterministic --fail-on-abort --quota "$quota" \
        ${FURCA_TEST_OPTIONS:-} < "$input" > "$build/$name.actual" 2>&1 || status=$?
    last=$(tail -n 1 "$build/$name.actual")
    if [ $status -ne $aborted ]; then
        fail "$name: exit status $status"
        cat "$build/$name.actual"
    elif [ -f "$here/tests/$name.expected" ]; then
        if diff -u "$here/tests/$name.expected" "$build/$name.actual"; then ok "$name"; else fail "$name"; fi
    else
        case "$last" in
            0\ passed* | *[!0-9]*\ passed,*) fail "$name"; cat "$build/$name.actual" ;;
            *\ passed,\ 0\ failed) ok "$name: $last" ;;
            *) fail "$name"; cat "$build/$name.actual" ;;
        esac
    fi
done

echo "$passed passed, $failed failed"
[ $failed -eq 0 ]
