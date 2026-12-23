#!/bin/sh
# Reads images and shared objects with LLVM's generic tools
# (furca-dwarf-emission spec, "Generic readers"):
#   - `llvm-dwarfdump --verify`, whose complaints must all be about the
#     vendor codes of object format §8.2;
#   - `llvm-dwarfdump --all` and `llvm-readelf --all`, which must not warn.
#
#   verify_dwarf.sh FILE...
#
# Prints a line per file; exits 1 when a file has no DWARF or a tool has
# any other complaint, 2 without the tools. LLVM_BIN names the directory of
# the tools; by default they are looked for on PATH, in Homebrew's llvm and
# in /usr/lib/llvm-*.
#
# The one vendor code that the tools complain about is DW_OP_UFORK_nth,
# 0xff, the first byte of an operation they do not know: --verify calls the
# expression of a location invalid, once per use. The tags, attributes and
# conventions of §8.2 they print as unknown, without a complaint. They also
# say once that they know no register names for the machine.
set -eu

[ $# -ge 1 ] || { echo "usage: verify_dwarf.sh FILE..." >&2; exit 2; }

tools=${LLVM_BIN:-}
if [ -z "$tools" ]; then
    found=$(command -v llvm-dwarfdump || true)
    for file in "$found" /opt/homebrew/opt/llvm/bin/llvm-dwarfdump /usr/local/opt/llvm/bin/llvm-dwarfdump \
        /usr/lib/llvm-*/bin/llvm-dwarfdump; do
        [ -n "$file" ] && [ -x "$file" ] && { tools=$(dirname "$file"); break; }
    done
fi
[ -n "$tools" ] && [ -x "$tools/llvm-dwarfdump" ] && [ -x "$tools/llvm-readelf" ] || {
    echo "verify_dwarf: llvm-dwarfdump and llvm-readelf not found; install LLVM or set LLVM_BIN" >&2
    exit 2
}

work=$(mktemp -d "${TMPDIR:-/tmp}/verify_dwarf.XXXXXX")
trap 'rm -rf "$work"' EXIT
failed=0
for file in "$@"; do
    if ! "$tools/llvm-readelf" --section-headers "$file" 2>&1 | grep -q ' \.debug_info '; then
        echo "FAIL $file: no .debug_info"
        failed=1
        continue
    fi
    "$tools/llvm-dwarfdump" --verify "$file" > "$work/verify" 2>&1 || true
    # A complaint is a line `error: ...` or `warning: ...`; the entries it
    # is about follow it. The counts at the end repeat the complaints.
    grep -E '^(error|warning): ' "$work/verify" |
        grep -v -E 'Aggregated error counts|occurred [0-9]+ time' > "$work/complaints" || true
    vendor=$(grep -c '^error: DIE contains invalid DWARF expression' "$work/complaints" || true)
    # Each such expression holds the byte ff that dwarfdump cannot decode.
    grep -v '^error: DIE contains invalid DWARF expression' "$work/complaints" > "$work/others" || true
    undecoded=$(grep -c '<decoding error> ff' "$work/verify" || true)
    [ "$undecoded" -ge "$vendor" ] || echo "$vendor invalid expressions, but only $undecoded with DW_OP_UFORK_nth" >> "$work/others"
    grep -q '^Verifying .debug_info' "$work/verify" || echo "llvm-dwarfdump --verify did not read it" >> "$work/others"
    "$tools/llvm-dwarfdump" --all "$file" 2> "$work/all" > /dev/null || echo "llvm-dwarfdump --all failed" >> "$work/others"
    grep -v ': Error in creating MCRegInfo$' "$work/all" >> "$work/others" || true
    "$tools/llvm-readelf" --all "$file" 2>> "$work/others" > /dev/null || echo "llvm-readelf --all failed" >> "$work/others"
    if [ -s "$work/others" ]; then
        echo "FAIL $file: $(sort "$work/others" | uniq -c | sort -rn | head -5)"
        failed=1
    else
        echo "ok   $file ($vendor expressions with DW_OP_UFORK_nth)"
    fi
done
exit $failed
