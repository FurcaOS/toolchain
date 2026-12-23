#!/bin/sh
# Compiles the Furca compiler's modules and test programs with the stage-0
# compiler (`furca compile`), links the test programs with `furca link`,
# runs them in furca-emu and compares what they print with their .expected
# files; runs compile/furca-compile on cases and compares what it prints.
#
#   compile/run-tests.sh [--slow] [NAME...]
#
# tests/tests.txt lists the steps, one per line; with --slow the steps of
# tests/slow.txt follow them:
#   library MODULE         compile <path>.furca of compile/, in the order
#                          listed
#   compile MODULE         compile tests/<path>.furca, in the order listed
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
#   script NAME            run tests/NAME.sh with that image and the
#                          directory build/tests/NAME; it passes when the
#                          script exits with status 0: tests/matrix.sh
#                          compares the compiler with `furca compile` over
#                          the corpus and the error cases, tests/opt_runs.sh
#                          runs the examples unoptimized and optimized,
#                          tests/dwarf_link.sh links them with DWARF
# With names, only the runs and checks of those modules or cases happen.
# The modules of link/ that the compiler shares (ufork.dev and the library
# modules of furca.link) are compiled first.
#
# First the Swift compiler's fixtures are written into compile/build
# (FurcaCompileFixtureTests with FURCA_WRITE_COMPILE_FIXTURES=1), unless
# FURCA_COMPILE_FIXTURES=keep; tests read them with `--fs ..`, and find a
# copy of compile/tests/errors in tests/errors.
#
# SHARDS is the number of processes of a `stage` step, by default half the
# processors, at most 6: each may use 1 GiB.
#
# FURCA and FURCA_EMU name the tools; by default the debug build of the
# compiler in compiler/.build, and the release build of furca-emu in
# emu/build/release, or the dev build when there is no release build.
# Exit status 0 when every run matches.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
link_dir=$root/link
FURCA=${FURCA:-$root/compiler/.build/debug/furca}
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
    echo "run-tests: writing the Swift compiler's fixtures"
    (cd "$root/compiler" && FURCA_WRITE_COMPILE_FIXTURES=1 swift test --filter FurcaCompileFixtureTests \
        > "$build/fixtures.log" 2>&1) || { cat "$build/fixtures.log" >&2; exit 2; }
fi
[ -f "$here/build/fixtures/list.txt" ] || { echo "run-tests: no fixtures in compile/build" >&2; exit 2; }
cp -R "$here/tests/errors" "$build/errors"

# compile ROOT MODULE: compiles ROOT/<path>.furca into build/<path>.o.
compile() {
    path=$(echo "$2" | tr . /)
    dir=$build/$(dirname "$path")
    (cd "$1" && "$FURCA" compile "$path.furca" --target os --module "$2" --output "$dir" -I "$build") || {
        echo "run-tests: compiling $2 failed" >&2
        exit 1
    }
}

# The modules of link/ that the compiler imports, in dependency order.
shared="ufork.dev furca.link.text furca.link.map furca.link.bytes furca.link.sha256 furca.link.io
    furca.link.result furca.link.elf furca.link.objects furca.link.array"
for module in $shared; do
    compile "$link_dir" "$module"
done

# link MODULE KEY...: links MODULE into build/<path>.elf with the stage-0
# linker; status 1 when linking fails.
link() {
    module=$1
    shift
    path=$(echo "$module" | tr . /)
    {
        echo "output $build/$path.elf"
        echo "kind image"
        echo "target os"
        echo "root $module"
        echo "search $build"
        echo "devices $*"
    } > "$build/$path.request"
    "$FURCA" link "$build/$path.request"
}

# The image of the compiler, which a `link furca.compile.main` step makes.
compiler_image=$build/furca/compile/main.elf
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

# wanted NAME: whether the names on the command line, if any, include NAME.
wanted() {
    [ $# -gt 1 ] || return 0
    name=$1
    shift
    for n in "$@"; do [ "$n" = "$name" ] && return 0; done
    return 1
}

# check_case NAME: runs compile/furca-compile with the arguments of
# tests/check/NAME.args, and the environment variables of
# tests/check/NAME.env if there is one, then prints the files of
# tests/check/NAME.files: an object as its size, any other file whole.
check_case() (
    cd "$build/work"
    status=0
    variables=
    [ ! -f "$here/tests/check/$1.env" ] || variables=$(cat "$here/tests/check/$1.env")
    # shellcheck disable=SC2046,SC2086 # the arguments are words
    env $variables "$here/furca-compile" --compiler "$compiler_image" $(cat "$here/tests/check/$1.args") || status=$?
    if [ -f "$here/tests/check/$1.files" ]; then
        while read -r file; do
            if [ ! -f "$file" ]; then
                echo "no file $file"
            elif [ "${file%.o}" != "$file" ]; then
                echo "file $file: $(wc -c < "$file" | tr -d ' ') bytes"
            else
                echo "file $file"
                cat "$file"
            fi
        done < "$here/tests/check/$1.files"
    fi
    exit $status
)

passed=0
failed=0
while read -r step module words; do
    case "$step" in
        '' | '#'*) continue ;;
        library) compile "$here" "$module" ;;
        compile) compile "$here/tests" "$module" ;;
        link)
            # shellcheck disable=SC2086 # the keys are words
            link "$module" $words || { echo "run-tests: linking $module failed" >&2; exit 1; }
            ;;
        run)
            wanted "$module" "$@" || continue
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
            # shellcheck disable=SC2086 # the keys are words
            if ! link "$module" $keys; then
                echo "FAIL $module: linking failed"
                failed=$((failed + 1))
                continue
            fi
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
            # shellcheck disable=SC2086 # the keys are words
            if link "$module" $words; then
                check "$module" "$path" "$here/tests/$path.expected" stage_shards "$path"
            else
                echo "FAIL $module: linking failed"
                failed=$((failed + 1))
            fi
            ;;
        check)
            wanted "$module" "$@" || continue
            check "check $module" "check/$module" "$here/tests/check/$module.expected" check_case "$module"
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
