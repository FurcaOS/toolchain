#!/bin/sh
# Compiles the linker's modules and test programs and links them with
# stage 0, the compiler and linker images in seed/, runs them in furca-emu
# and compares what they print with their .expected files.
#
#   link/run-tests.sh [--slow] [NAME...]
#
# tests/tests.txt lists the steps, one per line; with --slow the steps of
# tests/slow.txt follow them (tests that take minutes):
#   library MODULE         compile <path>.furca of link/
#   compile MODULE         compile tests/<path>.furca; a module comes after
#                          those that it imports
#   link MODULE [KEY...]   link MODULE with the devices KEY... into
#                          build/tests/<path>.elf, for a run that reads it
#   run MODULE [KEY...] [-- OPTION...]
#                          link MODULE with the devices KEY..., run it in
#                          link/build/tests with --deterministic and the
#                          furca-emu OPTIONs, standard input from
#                          tests/<path>.input if there is one, and compare
#                          standard output and standard error with
#                          tests/<path>.expected
#   agree MODULE [KEY...] [-- OPTION...]
#                          link MODULE with stage 0 and with the Furca
#                          linker (link/furca-link with the image of the
#                          run of furca.link.main, which must come first),
#                          compare the two images byte for byte, then run
#                          the Furca linker's image as `run` does
#   image NAME             run link/furca-link on tests/images/NAME.request
#                          in link/build/tests; compare what it prints and
#                          its exit status with tests/images/NAME.expected
#                          if there is one, otherwise the image it writes,
#                          images/NAME.elf, with stage 0's in
#                          fixtures/images
#   shared NAME            run link/furca-link on tests/shared/NAME.request
#                          in link/build/tests; compare what it prints and
#                          its exit status with tests/shared/NAME.expected
#   dynamic NAME FILE      run FILE, a dynamic program that a `shared` step
#                          wrote, in link/build/tests with
#                          `furca-emu run --lib-path shared`; compare its
#                          output with tests/shared/NAME.run.expected
# With names, only the runs of those modules happen. All modules are
# compiled and all images linked first, several at once (seed/compile-all,
# seed/link-all).
#
# FURCA and FURCA_EMU name the tools; by default stage 0, seed/furca, and
# the release build of furca-emu in
# emu/build/release, or the dev build when there is no release build (it
# runs about 70 times slower). Exit status 0 when every run matches.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
export FURCA="${FURCA:-$root/seed/furca}"
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
build=$here/build/tests
rm -rf "$build"
mkdir -p "$build"
# The objects that tests read (tests/fixtures/README.md).
cp -R "$here/tests/fixtures" "$build/fixtures"
steps=$build/steps.txt
cp "$here/tests/tests.txt" "$steps"
if [ "${1:-}" = --slow ]; then
    shift
    cat "$here/tests/slow.txt" >> "$steps"
fi

for tool in "$FURCA" "$FURCA_EMU"; do
    [ -x "$tool" ] || { echo "run-tests: $tool is not built" >&2; exit 2; }
done

# Compiles every module, then links the image of every step.
{
    echo "$here ufork.dev"
    awk -v here="$here" '$1 == "library" { print here, $2 } $1 == "compile" { print here "/tests", $2 }' "$steps"
} | "$root/seed/compile-all" "$build"
awk -v build="$build" '($1 == "link" || $1 == "run" || $1 == "agree") && !seen[$2]++ {
    path = $2
    gsub(/\./, "/", path)
    keys = ""
    for (i = 3; i <= NF && $i != "--"; i++) keys = keys " " $i
    request = build "/" path ".request"
    print "output " build "/" path ".elf" > request
    print "kind image" > request
    print "target os" > request
    print "root " $2 > request
    print "search " build > request
    print "devices" keys > request
    close(request)
    print request
}' "$steps" > "$build/requests.txt"
# shellcheck disable=SC2046 # the paths are words
"$root/seed/link-all" $(cat "$build/requests.txt") || exit 1

# The image of the Furca linker, which the run of furca.link.main links.
linker_image=$build/furca/link/main.elf

# furca_link MODULE KEY...: links MODULE into build/<path>.furca.elf with
# the Furca linker; its messages go to build/<path>.furca.log.
furca_link() {
    module=$1
    shift
    path=$(echo "$module" | tr . /)
    {
        echo "output $path.furca.elf"
        echo "kind image"
        echo "target os"
        echo "root $module"
        echo "search ."
        echo "devices $*"
    } > "$build/$path.furca.request"
    "$here/furca-link" --linker "$linker_image" --fs "$build" "$build/$path.furca.request" \
        > "$build/$path.furca.log" 2>&1
}

# check LABEL PATH EXPECTED COMMAND...: runs COMMAND, appends its exit
# status when it is not 0, and compares what it printed with EXPECTED.
check() {
    label=$1
    out=$build/$2.actual
    expected_file=$3
    shift 3
    status=0
    "$@" > "$out" 2>&1 || status=$?
    if [ $status -ne 0 ]; then
        echo "exit status $status" >> "$out"
    fi
    if cmp -s "$expected_file" "$out"; then
        echo "ok   $label"
        passed=$((passed + 1))
    else
        echo "FAIL $label"
        diff -u "$expected_file" "$out" || true
        failed=$((failed + 1))
    fi
}

passed=0
failed=0
while read -r step module words; do
    case "$step" in
        '' | '#'*) continue ;;
        library | compile | link) ;;
        run | agree)
            if [ $# -gt 0 ]; then
                wanted=no
                for name in "$@"; do [ "$name" = "$module" ] && wanted=yes; done
                [ $wanted = yes ] || continue
            fi
            keys=
            options=
            after=no
            for word in $words; do
                if [ $after = yes ]; then
                    options="$options $word"
                elif [ "$word" = -- ]; then
                    after=yes
                else
                    keys="$keys $word"
                fi
            done
            path=$(echo "$module" | tr . /)
            image=$build/$path.elf
            label=$module
            if [ "$step" = agree ]; then
                label="$module (Furca linker)"
                # shellcheck disable=SC2086 # the keys are words
                if ! furca_link "$module" $keys; then
                    echo "FAIL $label: linking failed"
                    cat "$build/$path.furca.log"
                    failed=$((failed + 1))
                    continue
                fi
                if ! cmp "$image" "$build/$path.furca.elf"; then
                    echo "FAIL $label: the images differ"
                    failed=$((failed + 1))
                    continue
                fi
                image=$build/$path.furca.elf
            fi
            input=/dev/null
            [ -f "$here/tests/$path.input" ] && input=$here/tests/$path.input
            # shellcheck disable=SC2086 # the options are words
            check "$label" "$path" "$here/tests/$path.expected" \
                sh -c 'cd "$1" && shift && exec "$@"' sh "$build" \
                "$FURCA_EMU" run "$image" --deterministic --fail-on-abort $options < "$input"
            ;;
        image)
            if [ $# -gt 0 ]; then
                wanted=no
                for name in "$@"; do [ "$name" = "$module" ] && wanted=yes; done
                [ $wanted = yes ] || continue
            fi
            mkdir -p "$build/images"
            expected=$here/tests/images/$module.expected
            if [ -f "$expected" ]; then
                check "image $module" "images/$module" "$expected" \
                    "$here/furca-link" --linker "$linker_image" --fs "$build" "$here/tests/images/$module.request"
            elif "$here/furca-link" --linker "$linker_image" --fs "$build" "$here/tests/images/$module.request" \
                    > "$build/images/$module.actual" 2>&1 &&
                 cmp "$build/fixtures/images/$module.elf" "$build/images/$module.elf"; then
                echo "ok   image $module"
                passed=$((passed + 1))
            else
                echo "FAIL image $module"
                cat "$build/images/$module.actual"
                failed=$((failed + 1))
            fi
            ;;
        shared | dynamic)
            if [ $# -gt 0 ]; then
                wanted=no
                for name in "$@"; do [ "$name" = "$module" ] && wanted=yes; done
                [ $wanted = yes ] || continue
            fi
            mkdir -p "$build/shared"
            if [ "$step" = shared ]; then
                # The file-system device makes no directories.
                output=$(sed -n 's/^output //p' "$here/tests/shared/$module.request")
                mkdir -p "$build/$(dirname "$output")"
                check "shared $module" "shared/$module" "$here/tests/shared/$module.expected" \
                    "$here/furca-link" --linker "$linker_image" --fs "$build" "$here/tests/shared/$module.request"
            else
                check "dynamic $module" "shared/$module.run" "$here/tests/shared/$module.run.expected" \
                    sh -c 'cd "$1" && shift && exec "$@"' sh "$build" \
                    "$FURCA_EMU" run "$words" --lib-path shared --deterministic --fail-on-abort < /dev/null
            fi
            ;;
        *) echo "run-tests: unknown step '$step'" >&2; exit 2 ;;
    esac
done < "$steps"

echo "$passed passed, $failed failed"
[ $failed -eq 0 ]
