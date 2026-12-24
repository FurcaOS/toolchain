#!/bin/sh
# Compares the modules in this directory with a checkout of uFork.
#
#   std/ufork/compare.sh UFORK
#
# Prints the modules that were changed, added or removed there, and the
# commits of both sides. Exit status 0 when all are the same, 1 when some
# differ, 2 for a usage error.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
if [ $# -ne 1 ] || [ ! -d "$1/lib" ]; then
    echo "usage: compare.sh UFORK, a directory with uFork's lib/" >&2
    exit 2
fi
ufork=$1

modules() { (cd "$1" && find . -name '*.asm' | sed 's,^\./,,'); }

status=0
for file in $( { modules "$here"; modules "$ufork/lib"; } | LC_ALL=C sort -u); do
    if [ ! -f "$ufork/lib/$file" ]; then
        echo "removed  $file"
    elif [ ! -f "$here/$file" ]; then
        echo "added    $file"
    elif ! cmp -s "$here/$file" "$ufork/lib/$file"; then
        echo "changed  $file"
    else
        continue
    fi
    status=1
done
cmp -s "$here/LICENSE" "$ufork/LICENSE" || { echo "changed  LICENSE"; status=1; }
echo "here:  $(cat "$here/COMMIT")"
echo "there: $(git -C "$ufork" rev-parse HEAD 2>/dev/null || echo "not a git checkout")"
[ $status -ne 0 ] || echo "the modules are the same"
exit $status
