#!/bin/sh
# Writes what the stage tests read into compile/build:
#   - fixtures/, a copy of tests/golden (its README.md explains it), and
#     fixtures/root.txt, the repository root, by which objects and IR JSON
#     name their source;
#   - corpus/<target>-<profile>/<root>/, the object and the IR JSON that
#     stage 0 (FURCA, by default seed/furca) writes for each module of
#     tests/golden/sources.txt, for the targets that tests/corpus.txt gives
#     it, in both profiles. Modules with errors have none.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
FURCA=${FURCA:-$root/seed/furca}
build=$here/build
rm -rf "$build/corpus" "$build/fixtures"
mkdir -p "$build/corpus"
cp -R "$here/tests/golden" "$build/fixtures"
echo "$root" > "$build/fixtures/root.txt"

# The entries of the corpus whose sources are in golden/sources.txt.
awk 'NR == FNR { source[$1] = 1; next }
     { sub(/#.*/, "") }
     NF >= 2 { path = $2; gsub(/\./, "/", path); if (($1 "/" path ".furca") in source) print }' \
    "$here/tests/golden/sources.txt" "$here/tests/corpus.txt" > "$build/corpus/entries.txt"
roots=$(awk '{ sub(/#.*/, "") } NF >= 2 && !seen[$1]++ { print $1 }' "$here/tests/corpus.txt")

# tree TARGET PROFILE: compiles the entries for TARGET, in order.
tree() {
    objects=$build/corpus/$1-$2
    while read -r dir module targets; do
        case " ${targets:-os} " in *" $1 "*) ;; *) continue ;; esac
        path=$(echo "$module" | tr . /)
        search="-I $objects/$dir"
        for r in $roots; do [ "$r" = "$dir" ] || search="$search -I $objects/$r"; done
        log=$objects/$dir/$path.log
        mkdir -p "$(dirname "$log")"
        status=0
        # shellcheck disable=SC2086 # the options are words
        "$FURCA" compile "$root/$dir/$path.furca" --target "$1" --profile "$2" --module "$module" \
            --output "$(dirname "$log")" --emit-ir $search > "$log" 2>&1 < /dev/null || status=$?
        # 1 is a module with errors.
        [ $status -le 1 ] || { cat "$log"; echo "$module" >> "$build/corpus/failed.txt"; } >&2
    done < "$build/corpus/entries.txt"
}
for target in os js rust fpga; do
    for profile in debug release; do tree $target $profile & done
done
wait
[ ! -f "$build/corpus/failed.txt" ]
