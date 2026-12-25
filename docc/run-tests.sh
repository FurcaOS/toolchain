#!/bin/sh
# Tests furca-docc (furca-docc spec).
#
#   docc/run-tests.sh [NAME...]
#
# Builds the program (docc/build.sh), then runs, at the same time:
#
# - pages: the pages of tests/src/demo/ equal those in tests/expected/,
#   without and with --private, and pass tests/check_html.awk;
# - errors: what docc/furca-docc prints and its exit status for the modules
#   of tests/src/errors/ and for wrong command lines equal
#   tests/expected/errors.txt, and no error leaves a page behind;
# - text: tests/lib/read_text.furca prints for each tests/text/NAME.furca
#   the text in NAME.txt; the extension for Visual Studio Code reads the
#   same files;
# - std: the pages of all modules of std/ pass tests/check_html.awk, and
#   two runs with different directories write the same bytes;
# - compiler: the compiler writes the same object, but for the digest of the
#   source, for a module with documentation comments and with ordinary ones
#   in their place, and accepts them where furca-docc does not.
#
# With names, only those run. With FURCA_UPDATE_EXPECTED=1, `pages` and
# `errors` write their expected files instead of comparing them. FURCA and
# FURCA_EMU name the tools, as for docc/build.sh. Exit status 0 when all
# tests pass. With FURCA_COMPILE_OPTIONS and FURCA_LINK_OPTIONS set to
# `--jit on`, the build takes seconds instead of minutes.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
FURCA=${FURCA:-$root/seed/furca}

"$here/build.sh"
build=$here/build/tests
rm -rf "$build"
mkdir -p "$build"
tests=$here/tests
docc=$here/furca-docc

# same EXPECTED ACTUAL: compares two files or directories, or with
# FURCA_UPDATE_EXPECTED=1 replaces the first by the second.
same() {
    if [ "${FURCA_UPDATE_EXPECTED:-}" = 1 ]; then
        rm -rf "$1"
        cp -R "$2" "$1"
    fi
    diff -ru "$1" "$2"
}

# check_pages DIRECTORY: checks all pages below it.
check_pages() (
    cd "$1"
    awk -f "$tests/check_html.awk" index.html modules/*.html
)

test_pages() {
    (cd "$tests/src" && "$docc" demo/*.furca --output "$build/pages/exported") || return 1
    "$docc" "$tests"/src/demo/*.furca --root "$tests/src" --private --output "$build/pages/private" || return 1
    for pages in exported private; do
        check_pages "$build/pages/$pages" || return 1
        cmp "$here/style.css" "$build/pages/$pages/style.css" || return 1
        rm "$build/pages/$pages/style.css"
    done
    same "$tests/expected/pages" "$build/pages"
}

# error_case ARGUMENT...: prints the command, what it prints and its status.
error_case() {
    echo "\$ furca-docc $*"
    status=0
    "$docc" --output "$build/errors/out/doc" "$@" 2>&1 || status=$?
    echo "exit status $status"
    [ ! -e "$build/errors/out" ] || { echo "output: $(find "$build/errors/out")"; rm -r "$build/errors/out"; }
}

test_errors() {
    mkdir -p "$build/errors"
    (
        cd "$tests/src"
        error_case errors/misplaced.furca errors/behavior.furca
        error_case errors/syntax.furca errors/bidi.furca errors/unterminated.furca demo/forms.furca missing.furca \
            errors/misplaced.furca
        error_case
        error_case demo/forms.furca --unknown
        error_case demo/forms.furca --root
        error_case demo/forms.furca --root errors
        error_case ../lib/read_text.furca
        error_case demo/forms.txt
        error_case "demo/a b.furca"
        error_case demo/forms.furca demo.forms.furca
    ) > "$build/errors/actual.txt"
    same "$tests/expected/errors.txt" "$build/errors/actual.txt"
}

test_text() {
    "$root/seed/compile-all" "$here/build/objects" --profile release <<END || return 1
$tests lib.read_text
END
    cat > "$build/read_text.request" <<END
output $build/read_text.elf
kind image
target os
profile release
root lib.read_text
search $here/build/objects
devices 3
END
    "$root/seed/link-all" "$build/read_text.request" || return 1
    mkdir -p "$build/text"
    count=0
    for source in "$tests"/text/*.furca; do
        example=$(basename "$source" .furca)
        { cat "$source"; echo end; } | "$FURCA_EMU" run "$build/read_text.elf" --fail-on-abort \
            --quota 268435456,1048576,4294967296 > "$build/text/$example.txt" || return 1
        diff -u "$tests/text/$example.txt" "$build/text/$example.txt" || return 1
        count=$((count + 1))
    done
    echo "$count examples"
}

test_std() {
    (cd "$root" && "$docc" std/*.furca --output "$build/std/a") &
    first=$!
    "$docc" "$root"/std/*.furca --root "$root" --output "$build/std/b/c" || return 1
    wait $first || return 1
    check_pages "$build/std/a" || return 1
    diff -r "$build/std/a" "$build/std/b/c" || return 1
    echo "$(ls "$build/std/a/modules" | wc -l | tr -d ' ') pages"
}

# compile DIRECTORY: compiles its modules with stage 0 into objects beside
# them; errors/misplaced.furca imports furca.link.text.
compile() (
    cd "$1"
    for module in compiled forms misplaced; do
        "$FURCA" compile "$module.furca" --target os --module "demo.$module" --output "$1" \
            -I "$here/build/objects" > "$module.log" 2>&1 || { cat "$module.log"; exit 1; }
        [ ! -s "$module.log" ] || { cat "$module.log"; exit 1; }
    done
)

test_compiler() {
    mkdir -p "$build/compiler/documented" "$build/compiler/ordinary"
    for source in "$tests/src/demo/compiled.furca" "$tests/src/demo/forms.furca" "$tests/src/errors/misplaced.furca"; do
        cp "$source" "$build/compiler/documented/"
        # Of the same length, so that no position changes.
        sed -e 's,///,// ,g' -e 's,/\*\*\([^*/]\),/* \1,g' -e 's,/\*\*$,/* ,' "$source" > "$build/compiler/ordinary/$(basename "$source")"
    done
    compile "$build/compiler/documented" &
    first=$!
    compile "$build/compiler/ordinary" || return 1
    wait $first || return 1
    for module in compiled misplaced; do
        # The digest of the source, 32 bytes in the module note, differs.
        a=$build/compiler/documented/$module.o
        b=$build/compiler/ordinary/$module.o
        [ "$(wc -c < "$a")" -eq "$(wc -c < "$b")" ] || { echo "$module: the sizes differ"; return 1; }
        cmp -l "$a" "$b" | awk -v module=$module '
            NR == 1 { first = $1 }
            { last = $1 }
            END { if (last - first >= 32) { print module ": the objects differ in bytes " first " to " last; exit 1 } }' ||
            return 1
    done
}

[ $# -gt 0 ] || set -- pages errors text std compiler
for name in "$@"; do
    case "$name" in
        pages | errors | text | std | compiler) ;;
        *) echo "run-tests: no test '$name'" >&2; exit 2 ;;
    esac
    (
        status=0
        "test_$name" > "$build/$name.log" 2>&1 || status=$?
        echo $status > "$build/$name.status"
    ) &
done
wait
failed=0
for name in "$@"; do
    if [ "$(cat "$build/$name.status")" = 0 ]; then
        echo "ok   $name$(sed -n '$s/^/: /p' "$build/$name.log")"
    else
        echo "FAIL $name"
        cat "$build/$name.log"
        failed=$((failed + 1))
    fi
done
echo "$(($# - failed)) passed, $failed failed"
[ $failed -eq 0 ]
