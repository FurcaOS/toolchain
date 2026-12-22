#!/bin/sh
# Compiles the linker's test programs, links them with the stage-0 linker
# (`furca link`), runs them in furca-emu and compares what they print with
# their .expected files.
#
#   link/run-tests.sh [--slow] [NAME...]
#
# tests/tests.txt lists the steps, one per line; with --slow the steps of
# tests/slow.txt follow them (tests that take minutes):
#   library MODULE         compile <path>.furca of link/, in the order listed
#   compile MODULE         compile tests/<path>.furca, in the order listed
#   run MODULE [KEY...] [-- OPTION...]
#                          link MODULE with the devices KEY..., run it with
#                          --deterministic and the furca-emu OPTIONs, and
#                          compare standard output and standard error with
#                          tests/<path>.expected
# With names, only the runs of those modules happen. The modules of link/
# (ufork.dev) are compiled first.
#
# FURCA and FURCA_EMU name the tools; by default the debug build of the
# compiler in compiler/.build, and the release build of furca-emu in
# emu/build/release, or the dev build when there is no release build (it
# runs about 70 times slower). Exit status 0 when every run matches.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
FURCA=${FURCA:-$root/compiler/.build/debug/furca}
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
build=$here/build/tests
rm -rf "$build"
mkdir -p "$build"
steps=$build/steps.txt
cp "$here/tests/tests.txt" "$steps"
if [ "${1:-}" = --slow ]; then
    shift
    cat "$here/tests/slow.txt" >> "$steps"
fi

for tool in "$FURCA" "$FURCA_EMU"; do
    [ -x "$tool" ] || { echo "run-tests: $tool is not built" >&2; exit 2; }
done

# compile ROOT MODULE: compiles ROOT/<path>.furca into build/<path>.o.
compile() {
    path=$(echo "$2" | tr . /)
    dir=$build/$(dirname "$path")
    (cd "$1" && "$FURCA" compile "$path.furca" --target os --module "$2" --output "$dir" -I "$build") || {
        echo "run-tests: compiling $2 failed" >&2
        exit 1
    }
}

compile "$here" ufork.dev

passed=0
failed=0
while read -r step module words; do
    case "$step" in
        '' | '#'*) continue ;;
        library) compile "$here" "$module" ;;
        compile) compile "$here/tests" "$module" ;;
        run)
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
            {
                echo "output $image"
                echo "kind image"
                echo "target os"
                echo "root $module"
                echo "search $build"
                echo "devices$keys"
            } > "$build/$path.request"
            if ! "$FURCA" link "$build/$path.request"; then
                echo "FAIL $module: linking failed"
                failed=$((failed + 1))
                continue
            fi
            status=0
            # shellcheck disable=SC2086 # the options are words
            "$FURCA_EMU" run "$image" --deterministic --fail-on-abort $options < /dev/null > "$build/$path.actual" 2>&1 \
                || status=$?
            if [ $status -ne 0 ]; then
                echo "exit status $status" >> "$build/$path.actual"
            fi
            if cmp -s "$here/tests/$path.expected" "$build/$path.actual"; then
                echo "ok   $module"
                passed=$((passed + 1))
            else
                echo "FAIL $module"
                diff -u "$here/tests/$path.expected" "$build/$path.actual" || true
                failed=$((failed + 1))
            fi
            ;;
        *) echo "run-tests: unknown step '$step'" >&2; exit 2 ;;
    esac
done < "$steps"

echo "$passed passed, $failed failed"
[ $failed -eq 0 ]
