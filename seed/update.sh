#!/bin/sh
# Replaces the images in seed/ by link/build/furca-link.elf and
# compile/build/furca-compile.elf, which link/bootstrap.sh --release and
# compile/bootstrap.sh --release make. README.md says when.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
for image in "$root/link/build/furca-link.elf" "$root/compile/build/furca-compile.elf"; do
    [ -f "$image" ] || { echo "update: no image $image; run the bootstraps with --release" >&2; exit 2; }
    # Only a debug image has a symbol table.
    if LC_ALL=C grep -aq '\.symtab' "$image"; then
        echo "update: $image is a debug build; run the bootstraps with --release" >&2
        exit 2
    fi
done
for image in "$root/link/build/furca-link.elf" "$root/compile/build/furca-compile.elf"; do
    name=$(basename "$image")
    # -n leaves the time out, so the same image packs to the same file.
    gzip -9nc "$image" > "$here/$name.gz.part"
    mv "$here/$name.gz.part" "$here/$name.gz"
    echo "update: $name.gz, $(wc -c < "$here/$name.gz" | tr -d ' ') bytes"
done
