#!/bin/sh
# The end-to-end matrix of the Furca compiler (compiler-bootstrap spec,
# "Agreement on a corpus"): compiles every module of
# compile/tests/corpus.txt for its targets in both profiles with --emit-ir,
# once with stage 0, `furca compile`, and once with compile/furca-compile,
# and compares what each printed on standard error, its exit status, the
# object and the IR JSON. Each compiler finds the imports among its own
# outputs, so the compiler's objects are the ones it imports. Debug objects
# are compared with --no-dwarf. Then it compiles every error case of
# compile/tests/errors with compile/furca-compile and compares what it
# prints with the case's .expected.
#
#   matrix.sh IMAGE BUILD
#
# IMAGE is the compiler image; BUILD a directory for the outputs. Runs the
# trees of the eight target and profile pairs at the same time. Prints a
# line per difference and a summary; exits 1 when anything differs.
# MATRIX_CORPUS names another corpus list, MATRIX_ERRORS the targets whose
# error cases to compile (empty for none). FURCA names stage 0, by default
# seed/furca, and FURCA_SEED_COMPILER the compiler image that it runs.
set -eu

[ $# -eq 2 ] || { echo "usage: matrix.sh IMAGE BUILD" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
image=$1
build=$2
FURCA=${FURCA:-$root/seed/furca}
wrapper=$here/furca-compile
rm -rf "$build"
mkdir -p "$build"

entries=$build/entries.txt
sed -e 's/#.*//' "${MATRIX_CORPUS:-$here/tests/corpus.txt}" | awk 'NF >= 2' > "$entries"
roots=$(awk '!seen[$1]++ { print $1 }' "$entries")

# tree TARGET PROFILE: compiles the modules for TARGET in PROFILE with both
# compilers; writes its differences into BUILD/<t>-<p>.log and the number
# of compiles into BUILD/<t>-<p>.count.
tree() {
    t=$1
    p=$2
    pair=$t-$p
    log=$build/$pair.log
    : > "$log"
    count=0
    dwarf=
    [ "$p" = release ] || dwarf=--no-dwarf
    while read -r dir module targets; do
        [ -n "$targets" ] || targets=os
        case " $targets " in *" $t "*) ;; *) continue ;; esac
        path=$(echo "$module" | tr . /)
        file=$dir/$path.furca
        for side in seed self; do
            out=$build/$side/$pair/$dir/$(dirname "$path")
            mkdir -p "$out"
            search=
            for r in $dir $roots; do
                case " $search " in *" -I $build/$side/$pair/$r "*) continue ;; esac
                search="$search -I $build/$side/$pair/$r"
            done
            status=0
            # shellcheck disable=SC2086 # the options are words
            if [ $side = seed ]; then
                (cd "$root" && "$FURCA" compile "$file" --target "$t" --profile "$p" --module "$module" \
                    --output "$out" --emit-ir $search) > "$out/${path##*/}.$side.err" 2>&1 || status=$?
            else
                (cd "$root" && "$wrapper" --compiler "$image" "$file" --target "$t" --profile "$p" \
                    --module "$module" --output "$out" --emit-ir $dwarf $search) \
                    > "$out/${path##*/}.$side.err" 2>&1 || status=$?
            fi
            echo "exit status $status" >> "$out/${path##*/}.$side.err"
        done
        count=$((count + 1))
        a=$build/seed/$pair/$dir/$path
        b=$build/self/$pair/$dir/$path
        # The two trees differ in name only; messages that name a search
        # directory name it with the tree's.
        sed "s#$build/seed/#$build/TREE/#g" "$a.seed.err" > "$a.seed.text"
        sed "s#$build/self/#$build/TREE/#g" "$b.self.err" > "$b.self.text"
        cmp -s "$a.seed.text" "$b.self.text" || {
            echo "DIFF $pair $file: standard error"
            diff "$a.seed.text" "$b.self.text" | head -10
        } >> "$log"
        for ext in o ir.json; do
            if [ -f "$a.$ext" ] || [ -f "$b.$ext" ]; then
                cmp -s "$a.$ext" "$b.$ext" 2>/dev/null || echo "DIFF $pair $file: .$ext" >> "$log"
            fi
        done
    done < "$entries"
    echo $count > "$build/$pair.count"
}

for t in os js rust fpga; do
    for p in debug release; do
        tree $t $p &
    done
done
wait

# The error cases, compiled from the repository root as the fixture test
# compiles them.
errors_log=$build/errors.log
: > "$errors_log"
errors=0
for t in ${MATRIX_ERRORS-os js fpga}; do
    for f in "$here"/tests/errors/$t/*.furca; do
        name=${f##*/}
        name=${name%.furca}
        rel=compile/tests/errors/$t/$name.furca
        out=$build/errors/$t
        mkdir -p "$out"
        status=0
        (cd "$root" && "$wrapper" --compiler "$image" "$rel" --target "$t" --output "$out" \
            -I compile/build/errors) > "$out/$name.actual" 2>&1 || status=$?
        [ $status -eq 0 ] || echo "exit status $status" >> "$out/$name.actual"
        errors=$((errors + 1))
        cmp -s "$here/tests/errors/$t/$name.expected" "$out/$name.actual" || {
            echo "DIFF $rel"
            diff "$here/tests/errors/$t/$name.expected" "$out/$name.actual" | head -10
        } >> "$errors_log"
    done
done

compiles=0
for c in "$build"/*.count; do compiles=$((compiles + $(cat "$c"))); done
cat "$build"/*-*.log "$errors_log"
differences=$(cat "$build"/*-*.log "$errors_log" | grep -c '^DIFF' || true)
echo "$compiles corpus compiles and $errors error cases: $differences differences"
[ "$differences" -eq 0 ]
