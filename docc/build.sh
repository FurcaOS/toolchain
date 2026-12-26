#!/bin/sh
# Builds furca-docc, the program that docc/furca-docc runs, into
# docc/build/furca-docc.elf.
#
#   docc/build.sh
#
# It uses the lexer and the parser of the compiler, and modules of the
# linker, as libraries. Stage 0, the compiler and linker in seed/, compiles
# and links everything, so only the release build of furca-emu has to be
# there. FURCA and FURCA_EMU name the tools and JOBS limits how many modules
# compile at once, as for seed/compile-all.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
[ -x "$FURCA_EMU" ] || { echo "build: $FURCA_EMU is not built" >&2; exit 2; }
build=$here/build
mkdir -p "$build"

# The modules, each after those that it imports.
{
    for module in ufork.dev furca.link.text furca.link.map furca.link.bytes furca.link.array furca.link.io; do
        echo "$root/link $module"
    done
    for module in source unicode diag token lex_lit lex semicolons ast parse parse_type parse_expr parse_decl \
        parse_module intmap; do
        echo "$root/compile furca.compile.$module"
    done
    for module in request comments doc_text html markdown tags signature decls pages main; do
        echo "$here furca.docc.$module"
    done
} | "$root/seed/compile-all" "$build/objects" --profile release

cat > "$build/furca-docc.request" <<END
output $build/furca-docc.elf
kind image
target os
profile release
root furca.docc.main
search $build/objects
devices 3 4 103
END
"$root/seed/link-all" "$build/furca-docc.request"
