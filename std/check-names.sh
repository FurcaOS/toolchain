#!/bin/sh
# Checks the names of the standard library:
#
# - std/ufork/exports.txt has a line for every export of every module in
#   std/ufork/, and no other line;
# - every wrapper that it names is exported by its module in std/;
# - every function and constant that a module in std/ exports is imported by
#   one of the tests in std/tests/;
# - every method of a record or enum that a module in std/ exports is called
#   by its name, `.method(`, in one of these tests, not only by its operator.
#
# Exit status: 0 when all is well, 1 with a line for each problem.
set -eu
cd "$(dirname "$0")"

scratch=$(mktemp -d "${TMPDIR:-/tmp}/furca-names.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

# The exports in the sources: `list.asm len`.
(cd ufork && find . -name '*.asm') | sed 's,^\./,,' | while read -r file; do
    awk -v file="$file" '
        { sub(/;.*/, "") }
        /^\.export/ { on = 1; sub(/^\.export/, "") }
        /^\.import/ || /^[^ \t]*:/ { on = 0 }
        on { for (i = 1; i <= NF; i++) print file, $i }' "ufork/$file"
done | LC_ALL=C sort > "$scratch/exports"
sed '/^#/d; /^$/d' ufork/exports.txt > "$scratch/table"
awk '{ print $1, $2 }' "$scratch/table" | LC_ALL=C sort > "$scratch/listed"
{
    LC_ALL=C comm -23 "$scratch/exports" "$scratch/listed" |
        awk '{ print "std/ufork/exports.txt does not list the export " $2 " of " $1 }'
    LC_ALL=C comm -13 "$scratch/exports" "$scratch/listed" |
        awk '{ print "std/ufork/exports.txt lists " $2 " of " $1 " more often than " $1 " exports it" }'
    awk 'NF < 3 || ($3 == "-" && NF < 4) {
        print "std/ufork/exports.txt has neither a wrapper nor a reason for " $2 " of " $1 }' "$scratch/table"
} > "$scratch/problems"

# The functions and constants that the modules in std/ export:
# `std.list length`.
for file in *.furca; do
    awk -v module="std.${file%.furca}" '
        $1 == "export" && ($2 == "fn" || $2 == "const") { sub(/[^A-Za-z0-9_].*/, "", $3); print module, $3 }' "$file"
done | LC_ALL=C sort -u > "$scratch/names"
awk 'NR == FNR { known[$1 "." $2] = 1; next }
     $3 != "-" && !($3 in known) { print "std/ufork/exports.txt names " $3 ", which std/ does not export" }' \
    "$scratch/names" "$scratch/table" >> "$scratch/problems"

# The names that the tests import: `import { a, b as c } from std.list`.
cat tests/*.furca | tr '\n' ' ' | sed 's/import {/\
{/g' | sed -n 's/^{\([^}]*\)} from \(std\.[a-z_]*\).*/\2 \1/p' | tr ',' ' ' |
    awk '{ for (i = 2; i <= NF; i++) if ($i == "as") i++; else print $1, $i }' | LC_ALL=C sort -u > "$scratch/tested"
LC_ALL=C comm -23 "$scratch/names" "$scratch/tested" |
    awk '{ print "no test imports " $2 " of " $1 }' >> "$scratch/problems"

# The methods of the exported records and enums: `std.fixed Fixed plus`.
for file in *.furca; do
    awk -v module="std.${file%.furca}" '
        /^export (record|enum) / { type = $3; sub(/[^A-Za-z0-9_].*/, "", type) }
        /^}/ { type = "" }
        type != "" && /^    fn / { name = $2; sub(/[^A-Za-z0-9_].*/, "", name); print module, type, name }' "$file"
done | LC_ALL=C sort -u > "$scratch/methods"
while read -r module type name; do
    grep -q "\\.$name(" tests/*.furca || echo "no test calls the method $name of $type of $module"
done < "$scratch/methods" >> "$scratch/problems"

if [ -s "$scratch/problems" ]; then
    cat "$scratch/problems"
    exit 1
fi
echo "std: $(wc -l < "$scratch/exports" | tr -d ' ') exports of uFork's library are listed," \
    "$(wc -l < "$scratch/names" | tr -d ' ') names" \
    "and $(wc -l < "$scratch/methods" | tr -d ' ') methods are tested"
