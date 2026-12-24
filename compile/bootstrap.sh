#!/bin/sh
# Builds the Furca compiler and checks it against itself
# (compiler-bootstrap spec):
#   1. stage 0, the compiler image in seed/, compiles the modules of link/
#      that the compiler imports and the compiler's own modules into
#      objects A, without DWARF;
#   2. the Furca linker, link/furca-link, links them into stage 1;
#   3. stage 1, through compile/furca-compile, compiles the same modules
#      with the same options into objects B, each module importing the
#      objects of B;
#   4. every object of B must equal its object of A byte for byte. When a
#      change to the compiler changes what it writes, A, written by the
#      compiler in seed/, differs; then the script links B into stage 1
#      again, which compiles the modules again and must write B. If it does
#      not, the script prints the first module, offset and section that
#      differ, and exits with status 1;
#   5. stage 1 compiles the modules again with DWARF into objects C, and
#      the Furca linker links them into stage 2, which LLVM's tools must
#      read (tests/verify_dwarf.sh) and which becomes
#      compile/build/furca-compile.elf, the image that compile/furca-compile
#      runs by default. A release build has no DWARF to read. The assembler
#      is linked from the same objects into
#      compile/build/furca-assemble.elf, for compile/furca-assemble.
# Every stage compiles a copy of the sources taken at the start.
#
#   compile/bootstrap.sh [--release] [--optimize-check]
#
# --release compiles and links with the profile release. --optimize-check
# then checks the optimizer on the compiler itself
# (furca-ir-optimization spec): stage 1 compiles the modules with
# --optimize, the Furca linker links them into stage1-opt, and stage1-opt
# must compile the whole corpus as stage 1 does, and its error cases as
# expected (tests/matrix.sh). Modules of the
# same depth of imports compile at the same time, at most $JOBS at once
# (by default the number of processors, at most 6: a large module takes
# up to 2 GiB). FURCA and FURCA_EMU name the
# tools, as for compile/run-tests.sh; the linker image is
# link/build/furca-link.elf, which link/bootstrap.sh makes.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
FURCA=${FURCA:-$root/seed/furca}
if [ -z "${FURCA_EMU:-}" ]; then
    FURCA_EMU=$root/emu/build/release/furca-emu
    [ -x "$FURCA_EMU" ] || FURCA_EMU=$root/emu/build/dev/furca-emu
fi
export FURCA_EMU
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
[ "$JOBS" -le 6 ] || JOBS=6
profile=debug
optimize_check=no
while [ $# -gt 0 ]; do
    case "$1" in
        --release) profile=release; shift ;;
        --optimize-check) optimize_check=yes; shift ;;
        *) echo "usage: bootstrap.sh [--release] [--optimize-check]" >&2; exit 64 ;;
    esac
done
for tool in "$FURCA" "$FURCA_EMU"; do
    [ -x "$tool" ] || { echo "bootstrap: $tool is not built" >&2; exit 2; }
done
[ -f "$root/link/build/furca-link.elf" ] || {
    echo "bootstrap: no linker image link/build/furca-link.elf; run link/bootstrap.sh" >&2
    exit 2
}

build=$here/build/bootstrap
rm -rf "$build"
mkdir -p "$build"

# The modules: those of link/ that the compiler imports, then the
# compiler's, in dependency order.
shared="ufork.dev furca.link.text furca.link.map furca.link.bytes furca.link.sha256 furca.link.io
    furca.link.result furca.link.elf furca.link.objects furca.link.array furca.link.url"
own=$(awk '$1 == "compile" { print $2 }' "$here/tests/corpus.txt")

# Both stages compile a copy of the sources, so that editing them while
# the bootstrap runs changes nothing.
src=$build/src
mkdir -p "$src/link/furca" "$src/compile/furca"
cp -R "$root/link/ufork" "$src/link/ufork"
cp -R "$root/link/furca/link" "$src/link/furca/link"
cp -R "$here/furca/compile" "$src/compile/furca/compile"

# dir MODULE: the directory that holds the module's source.
dir() {
    case "$1" in
        ufork.* | furca.link.*) echo "$src/link" ;;
        *) echo "$src/compile" ;;
    esac
}

# The depth of each module: 0 without imports among the modules, else one
# more than the deepest import. Written as lines `DEPTH MODULE`.
for module in $shared $own; do
    path=$(echo "$module" | tr . /)
    imports=$(grep -o '} from [a-z0-9_.]*' "$(dir "$module")/$path.furca" | sed 's/.* from //' | tr '\n' ' ')
    echo "$module $imports"
done | awk '
    { module[NR] = $1; known[$1] = 1; line[$1] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            m = module[i]; n = split(line[m], w, " "); d = 0
            for (j = 2; j <= n; j++) if (w[j] in known && depth[w[j]] + 1 > d) d = depth[w[j]] + 1
            depth[m] = d
            print d, m
        }
    }' > "$build/depths.txt"
deepest=$(awk '$1 > max { max = $1 } END { print max + 0 }' "$build/depths.txt")

# compile_one STAGE MODULE OBJECTS [OPTION...]: compiles MODULE with stage
# 0 (`furca compile`) or with the image STAGE into OBJECTS, importing from
# OBJECTS; writes what it printed into OBJECTS/<path>.log and fails as the
# compiler does.
compile_one() {
    stage=$1
    module=$2
    objects=$3
    shift 3
    path=$(echo "$module" | tr . /)
    out=$objects/$(dirname "$path")
    mkdir -p "$out"
    if [ "$stage" = 0 ]; then
        (cd "$(dir "$module")" && "$FURCA" compile "$path.furca" --target os --profile "$profile" \
            --module "$module" --output "$out" -I "$objects" "$@") > "$objects/$path.log" 2>&1
    else
        (cd "$(dir "$module")" && "$here/furca-compile" --compiler "$stage" "$path.furca" --target os \
            --profile "$profile" --module "$module" --output "$out" -I "$objects" "$@") \
            > "$objects/$path.log" 2>&1
    fi
}

# compile_all STAGE OBJECTS [OPTION...]: compiles every module, depth by
# depth, at most JOBS at once.
compile_all() {
    stage=$1
    objects=$2
    shift 2
    mkdir -p "$objects"
    depth=0
    while [ $depth -le "$deepest" ]; do
        running=0
        for module in $(awk -v d=$depth '$1 == d { print $2 }' "$build/depths.txt"); do
            ( compile_one "$stage" "$module" "$objects" "$@" || echo "$module" >> "$objects/failed.txt" ) &
            running=$((running + 1))
            if [ $running -ge "$JOBS" ]; then
                wait
                running=0
            fi
        done
        wait
        if [ -f "$objects/failed.txt" ]; then
            for module in $(cat "$objects/failed.txt"); do
                echo "bootstrap: compiling $module failed:" >&2
                cat "$objects/$(echo "$module" | tr . /).log" >&2
            done
            exit 1
        fi
        depth=$((depth + 1))
    done
}

# link_stage IMAGE OBJECTS [ROOT]: links the compiler, or the module ROOT,
# from OBJECTS with the Furca linker.
link_stage() {
    {
        echo "output $1"
        echo "kind image"
        echo "target os"
        echo "profile $profile"
        echo "root ${3:-furca.compile.main}"
        echo "search $2"
        echo "devices 3 4 103"
    } > "$build/$1.request"
    # The compiler is a larger image than the linker itself: with the
    # linker's RAM limit, the heap stays near it and garbage collection
    # takes most of the time. It also needs more than the linker's memory
    # quota, which counts every quad allocated.
    FURCA_LINK_QUOTA=${FURCA_LINK_QUOTA:-274877906944,268435456,17592186044416} \
        FURCA_LINK_OPTIONS="--ram-max 67108864 ${FURCA_LINK_OPTIONS:-}" \
        "$root/link/furca-link" --fs "$build" "$build/$1.request"
}

# section OBJECT OFFSET: the section of the relocatable ELF64 OBJECT
# (little-endian) that holds OFFSET.
section() {
    od -An -v -tu1 "$1" | awk -v at="$2" '
        { for (i = 1; i <= NF; i++) b[n++] = $i }
        function le(o, k,    v, i) { v = 0; for (i = k - 1; i >= 0; i--) v = v * 256 + b[o + i]; return v }
        function str(o,    s) { s = ""; while (b[o] != 0) s = s sprintf("%c", b[o++]); return s }
        END {
            shoff = le(40, 8); shentsize = le(58, 2); shnum = le(60, 2); shstrndx = le(62, 2)
            names = le(shoff + shstrndx * shentsize + 24, 8)
            for (i = 1; i < shnum; i++) {
                h = shoff + i * shentsize
                offset = le(h + 24, 8); size = le(h + 32, 8)
                if (le(h + 4, 4) != 8 && at >= offset && at < offset + size) { print str(names + le(h, 4)); exit }
            }
            if (at < 64) print "the ELF header"
            else if (at >= shoff) print "the section headers"
            else print "padding between sections"
        }'
}

seconds() { date +%s; }

started=$(seconds)
echo "bootstrap: stage 0 compiles $(wc -l < "$build/depths.txt" | tr -d ' ') modules"
compile_all 0 "$build/a"
echo "bootstrap: linking stage 1 with the Furca linker"
link_stage stage1.elf a
echo "bootstrap: stage 1 compiles the modules (--no-dwarf)"
before=$(seconds)
compile_all "$build/stage1.elf" "$build/b" --no-dwarf
echo "bootstrap: stage 1 compiled them in $(($(seconds) - before)) s"

# difference OBJECTS OTHER: prints the first module whose objects differ,
# and where; status 1 when all are the same.
difference() {
    for module in $(awk '{ print $2 }' "$build/depths.txt"); do
        path=$(echo "$module" | tr . /)
        a=$1/$path.o
        b=$2/$path.o
        cmp -s "$a" "$b" && continue
        first=$(cmp "$a" "$b" 2>&1 | awk '/differ/ { sub(/,$/, "", $5); print $5 - 1; exit }
                                        /EOF/ { print "end"; exit }')
        if [ "$first" = end ]; then
            echo "the objects of $module differ in length: $(wc -c < "$a") and $(wc -c < "$b") bytes"
        else
            echo "the objects of $module differ from byte $first, in $(section "$a" "$first")"
        fi
        return 0
    done
    return 1
}
if found=$(difference "$build/a" "$build/b"); then
    echo "bootstrap: the compiler in seed/ writes other objects: $found"
    echo "bootstrap: linking stage 1 again, from its own objects"
    mv "$build/stage1.elf" "$build/stage1-seed.elf"
    link_stage stage1.elf b
    echo "bootstrap: stage 1 compiles the modules again (--no-dwarf)"
    compile_all "$build/stage1.elf" "$build/b2" --no-dwarf
    if found=$(difference "$build/b" "$build/b2"); then
        echo "bootstrap: no fixed point: $found" >&2
        exit 1
    fi
fi
echo "bootstrap: fixed point: stage 1 writes the objects that it was linked from"

echo "bootstrap: stage 1 compiles the modules with DWARF"
compile_all "$build/stage1.elf" "$build/c"
echo "bootstrap: linking stage 2 with the Furca linker"
link_stage stage2.elf c
[ "$profile" = release ] || sh "$here/tests/verify_dwarf.sh" "$build/stage2.elf" || {
    echo "bootstrap: LLVM's tools do not accept the DWARF of stage 2" >&2
    exit 1
}
cp "$build/stage2.elf" "$here/build/furca-compile.elf"
link_stage assemble.elf c furca.compile.asm_main
cp "$build/assemble.elf" "$here/build/furca-assemble.elf"
size=$(wc -c < "$build/stage2.elf" | tr -d ' ')
echo "bootstrap: compile/build/furca-compile.elf is stage 2, $size bytes"

if [ $optimize_check = yes ]; then
    echo "bootstrap: stage 1 compiles the modules with --optimize"
    compile_all "$build/stage1.elf" "$build/o" --optimize
    echo "bootstrap: linking stage1-opt with the Furca linker"
    link_stage stage1-opt.elf o
    echo "bootstrap: stage1-opt compiles the corpus"
    if FURCA=$root/seed/furca FURCA_SEED_COMPILER=$build/stage1.elf \
        sh "$here/tests/matrix.sh" "$build/stage1-opt.elf" "$build/matrix-opt" > "$build/matrix-opt.log" 2>&1; then
        echo "bootstrap: stage1-opt agrees with stage 1: $(tail -1 "$build/matrix-opt.log")"
    else
        cat "$build/matrix-opt.log" >&2
        echo "bootstrap: stage1-opt does not agree with stage 1" >&2
        exit 1
    fi
fi
echo "bootstrap: $(($(seconds) - started)) s in all"
