#!/bin/sh
# Compiles the Furca compiler's modules and test programs and links them
# with stage 0, the compiler and linker images in seed/, runs them in
# furca-emu and compares what they print with their .expected files; runs
# compile/furca-compile on cases and compares what it prints.
#
#   compile/run-tests.sh [--slow] [NAME...]
#
# tests/tests.txt lists the steps, one per line; with --slow the steps of
# tests/slow.txt follow them:
#   library MODULE         compile <path>.furca of compile/
#   compile MODULE         compile tests/<path>.furca; a module comes after
#                          those that it imports
#   link MODULE [KEY...]   link MODULE with the devices KEY... into
#                          build/tests/<path>.elf, for a later step
#   run MODULE [KEY...] [-- OPTION...]
#                          link MODULE with the devices KEY..., run it in
#                          compile/build/tests with --deterministic,
#                          --ram-max 67108864 and the furca-emu OPTIONs, standard input from
#                          tests/<path>.input if there is one, and compare
#                          standard output and standard error with
#                          tests/<path>.expected
#   stage MODULE [KEY...]  link MODULE and run it at the repository root over
#                          the sources of build/fixtures/sources.txt, split
#                          by size over $SHARDS processes at the same time,
#                          each reading its lines from standard input. It
#                          prints dumps, each after a line `%%% FIXTURE`,
#                          which must equal the file FIXTURE (after
#                          `%%x FIXTURE`, its bytes in hexadecimal), and notes,
#                          `%%! TEXT`, whose `N of M ... agree` are added up
#   check NAME             run compile/furca-compile in build/tests/work
#                          with the arguments of tests/check/NAME.args (one
#                          line, split into words) and the compiler image
#                          that a `link furca.compile.main` step wrote;
#                          compare what it prints, its exit status and the
#                          files listed in tests/check/NAME.files (if any;
#                          one path per line, relative to build/tests/work)
#                          with tests/check/NAME.expected. The files of
#                          tests/check/src are in build/tests/src, so that
#                          `../src/FILE` names a file outside the working
#                          directory; tests/check/NAME.env, if there is
#                          one, holds VARIABLE=VALUE words for its
#                          environment
#   assemble NAME          the same with compile/furca-assemble, the files
#                          tests/assemble/NAME.* and the image that a
#                          `link furca.compile.asm_main` step wrote
#   script NAME            run tests/NAME.sh with that image and the
#                          directory build/tests/NAME; it passes when the
#                          script exits with status 0: tests/matrix.sh
#                          compares the compiler with stage 0 over the
#                          corpus and checks the error cases, tests/opt_runs.sh
#                          runs the examples unoptimized and optimized,
#                          tests/dwarf_link.sh links them with DWARF
# With names, only the runs and checks of those modules or cases happen.
# The modules, with those of link/ that they import, are compiled and the
# images linked first, several at once (seed/compile-all, seed/link-all);
# with names, only those that the named steps need.
#
# Before that, tests/write_corpus.sh writes what the stage tests read into
# compile/build, unless FURCA_COMPILE_FIXTURES=keep; tests read it with
# `--fs ..`, and find a copy of compile/tests/errors in tests/errors.
#
# With FURCA_UPDATE_GOLDEN=1, a stage step writes the dumps that it prints
# into tests/golden and tests/errors instead of comparing them: for a
# change to the compiler that is meant to change them.
#
# SHARDS is the number of processes of a `stage` step, by default half the
# processors, at most 6: each may use 1 GiB.
#
# FURCA and FURCA_EMU name the tools; by default stage 0, seed/furca, and
# the release build of furca-emu in emu/build/release, or the dev build when
# there is no release build.
# Exit status 0 when every run matches.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
link_dir=$root/link
export FURCA="${FURCA:-$root/seed/furca}"
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
build=$here/build/tests
rm -rf "$build"
mkdir -p "$build"
mkdir -p "$build/work"
cp -R "$here/tests/check/src" "$build/src"
steps=$build/steps.txt
cp "$here/tests/tests.txt" "$steps"
if [ "${1:-}" = --slow ]; then
    shift
    cat "$here/tests/slow.txt" >> "$steps"
fi

for tool in "$FURCA" "$FURCA_EMU"; do
    [ -x "$tool" ] || { echo "run-tests: $tool is not built" >&2; exit 2; }
done

if [ "${FURCA_COMPILE_FIXTURES:-}" != keep ]; then
    echo "run-tests: stage 0 compiles the corpus of the stage tests"
    "$here/tests/write_corpus.sh"
fi
[ -f "$here/build/fixtures/sources.txt" ] || { echo "run-tests: no fixtures in compile/build" >&2; exit 2; }
cp -R "$here/tests/errors" "$build/errors"

# wanted NAME: whether the names on the command line, if any, include NAME.
wanted() {
    [ $# -gt 1 ] || return 0
    name=$1
    shift
    for n in "$@"; do [ "$n" = "$name" ] && return 0; done
    return 1
}

# The images: those of `link` steps, which `check` and `script` steps use,
# and those of the wanted `run` and `stage` steps. `needed` names their
# modules and, without names, those of every `compile` step.
: > "$build/requests.txt"
needed=
while read -r step module words; do
    case "$step" in
        run | stage) wanted "$module" "$@" || continue ;;
        link) ;;
        compile)
            [ $# -gt 0 ] || needed="$needed $module"
            continue
            ;;
        *) continue ;;
    esac
    needed="$needed $module"
    path=$(echo "$module" | tr . /)
    mkdir -p "$build/$(dirname "$path")"
    {
        echo "output $build/$path.elf"
        echo "kind image"
        echo "target os"
        echo "root $module"
        echo "search $build"
        echo "devices ${words%%--*}"
    } > "$build/$path.request"
    echo "$build/$path.request" >> "$build/requests.txt"
done < "$steps"
{
    awk -v dir="$link_dir" '$1 == "link" { print dir, $2 }' "$here/tests/corpus.txt"
    awk -v here="$here" '$1 == "library" { print here, $2 } $1 == "compile" { print here "/tests", $2 }' "$steps"
} | ONLY=$needed "$root/seed/compile-all" "$build"
# shellcheck disable=SC2046 # the paths are words
"$root/seed/link-all" $(cat "$build/requests.txt") || exit 1

# The image of the compiler, which a `link furca.compile.main` step makes.
compiler_image=$build/furca/compile/main.elf
# That of the assembler, which a `link furca.compile.asm_main` step makes.
assembler_image=$build/furca/compile/asm_main.elf
# The RAM limit of the runs, in quads: the stage tests hold every fixture
# of a module at once, and near the emulator's default limit of 4 M quads
# it spends most of its time collecting garbage.
ram_max=67108864

# check LABEL PATH EXPECTED COMMAND...: runs COMMAND, appends its exit
# status when it is not 0, and compares what it printed with EXPECTED.
check() {
    label=$1
    out=$build/$2.actual
    expected_file=$3
    shift 3
    mkdir -p "$(dirname "$out")"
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

# stage_shards MODULE_PATH: runs build/MODULE_PATH.elf over the sources in
# $SHARDS processes, and prints what they printed with their counts added
# up; status 1 when a process failed or gave no count.
# The quotas count all that a process ever used, and suffice for the whole
# corpus in one process.
SHARDS=${SHARDS:-$(($(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2) / 2))}
[ "$SHARDS" -ge 1 ] || SHARDS=1
[ "$SHARDS" -le 6 ] || SHARDS=6
stage_shards() (
    shards=$build/$1.shards
    mkdir -p "$shards"
    # The largest source first, each to the shard with the least so far.
    (cd "$root" && while read -r source prefix; do
        echo "$(wc -c < "$source") $source $prefix"
    done < "$here/build/fixtures/sources.txt") | sort -rn | awk -v n="$SHARDS" -v dir="$shards" '
        { k = 0; for (i = 1; i < n; i++) if (load[i] + 0 < load[k] + 0) k = i
          load[k] += $1 + 500; print $2, $3 > (dir "/" k ".in") }
        END { for (i = 0; i < n; i++) print "end" > (dir "/" i ".in") }'
    k=0
    while [ $k -lt "$SHARDS" ]; do
        (
            status=0
            "$FURCA_EMU" run "$build/$1.elf" --deterministic --fail-on-abort --ram-max 33554432 --fs "$root" \
                --quota 1099511627776,17179869184,70368744177664 < "$shards/$k.in" > "$shards/$k.out" 2>&1 || status=$?
            [ $status -eq 0 ] || echo "%%! shard $k: exit status $status" >> "$shards/$k.out"
            # Each dump but its last newline, which `dump` adds.
            [ "${FURCA_UPDATE_GOLDEN:-}" != 1 ] || LC_ALL=C awk -v root="$root/compile/tests" '
                function done() { if (file != "") close(file); file = ""; held = 0 }
                /^%%! / { next }
                /^%%[%x] / {
                    done()
                    if ($1 == "%%%" && $2 ~ /^compile\/(build\/fixtures|tests\/errors)\//) {
                        file = $2
                        sub(/^compile\/tests/, root, file)
                        sub(/^compile\/build\/fixtures/, root "/golden", file)
                        printf "" > file
                    }
                    next
                }
                file != "" { if (held) print line > file; line = $0; held = 1 }' "$shards/$k.out"
            # The same stream with the fixtures in place of the dumps.
            LC_ALL=C grep -a -v '^%%! ' "$shards/$k.out" > "$shards/$k.actual" || true
            LC_ALL=C grep -a '^%%[%x] ' "$shards/$k.out" | while read -r mark fixture; do
                echo "$mark $fixture"
                if [ "$mark" = %%x ]; then
                    # macOS's od ends with an empty line.
                    od -An -v -tx1 "$root/$fixture" | tr -d ' ' | sed '/^$/d'
                else
                    cat "$root/$fixture"
                    echo
                fi
            done > "$shards/$k.expected"
            LC_ALL=C grep -a '^%%! ' "$shards/$k.out" | sed 's/^%%! //' > "$shards/$k.notes" || true
            cmp -s "$shards/$k.expected" "$shards/$k.actual" || {
                echo "shard $k: the dumps differ"
                diff -a -U 2 "$shards/$k.expected" "$shards/$k.actual" | cut -c 1-300 | head -40
            } >> "$shards/$k.notes"
        ) &
        k=$((k + 1))
    done
    wait
    cat "$shards"/*.notes | awk -v n="$SHARDS" '
        /^[0-9]+ of [0-9]+ .* agree$/ {
            a += $1; b += $3; counts++
            sub(/^[0-9]+ of [0-9]+ /, ""); what = $0
            next
        }
        { print }
        END { print a + 0 " of " b + 0 " " what; exit counts != n }'
)

# check_case KIND NAME: runs compile/furca-compile, or furca-assemble for
# the kind `assemble`, with the arguments of tests/KIND/NAME.args, and the
# environment variables of tests/KIND/NAME.env if there is one, then
# prints the files of tests/KIND/NAME.files: an object as its size, any
# other file whole.
check_case() (
    cd "$build/work"
    status=0
    variables=
    if [ "$1" = assemble ]; then
        command="$here/furca-assemble --assembler $assembler_image"
    else
        command="$here/furca-compile --compiler $compiler_image"
    fi
    case=$here/tests/$1/$2
    [ ! -f "$case.env" ] || variables=$(cat "$case.env")
    # shellcheck disable=SC2046,SC2086 # the arguments are words
    env $variables $command $(cat "$case.args") || status=$?
    if [ -f "$case.files" ]; then
        while read -r file; do
            if [ ! -f "$file" ]; then
                echo "no file $file"
            elif [ "${file%.o}" != "$file" ]; then
                echo "file $file: $(wc -c < "$file" | tr -d ' ') bytes"
            else
                echo "file $file"
                cat "$file"
            fi
        done < "$case.files"
    fi
    exit $status
)

passed=0
failed=0
while read -r step module words; do
    case "$step" in
        '' | '#'*) continue ;;
        library | compile | link) ;;
        run)
            wanted "$module" "$@" || continue
            case "$words" in *--*) options=${words#*-- } ;; *) options= ;; esac
            path=$(echo "$module" | tr . /)
            input=/dev/null
            [ -f "$here/tests/$path.input" ] && input=$here/tests/$path.input
            # shellcheck disable=SC2086 # the options are words
            check "$module" "$path" "$here/tests/$path.expected" \
                sh -c 'cd "$1" && shift && exec "$@"' sh "$build" \
                "$FURCA_EMU" run "$build/$path.elf" --deterministic --fail-on-abort --ram-max "$ram_max" $options \
                < "$input"
            ;;
        stage)
            wanted "$module" "$@" || continue
            path=$(echo "$module" | tr . /)
            check "$module" "$path" "$here/tests/$path.expected" stage_shards "$path"
            ;;
        check | assemble)
            wanted "$module" "$@" || continue
            check "$step $module" "$step/$module" "$here/tests/$step/$module.expected" check_case "$step" "$module"
            ;;
        script)
            wanted "$module" "$@" || continue
            if sh "$here/tests/$module.sh" "$compiler_image" "$build/$module" > "$build/$module.log" 2>&1; then
                echo "ok   $module: $(tail -1 "$build/$module.log")"
                passed=$((passed + 1))
            else
                echo "FAIL $module"
                cat "$build/$module.log"
                failed=$((failed + 1))
            fi
            ;;
        *) echo "run-tests: unknown step '$step'" >&2; exit 2 ;;
    esac
done < "$steps"

echo "$passed passed, $failed failed"
[ $failed -eq 0 ]
