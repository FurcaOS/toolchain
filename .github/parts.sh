#!/bin/sh
# Says which parts of the compiler workflow have to run, and where the others
# find what they need.
#
#   .github/parts.sh
#
# The table below names for each part the files that its job reads and the
# parts whose programs it uses. The key of a part is a hash of these files,
# with their names and modes, and of the keys of the parts that it uses. A
# job that passes keeps its result as an artifact PART-KEY. When there is
# one, from any branch, the part passed with the same sources.
#
# Writes one line to $GITHUB_OUTPUT, parts={"PART": {...}, ...}, with
#   name   the name of the artifact, PART-KEY
#   run    the run that has it, or "" when the part has to run
#   files  the patterns of its files for the sparse checkout of its job. The
#          job then has no other files, and fails when the table lacks one.
#
# All parts have to run when the run was started by hand, and when the
# artifacts cannot be looked up, as without gh. Artifacts of runs from other
# repositories do not count: a pull request from a fork can give its
# artifacts any name, and the later parts run the programs in them.
#
# Needs a checkout of the commit, of which only the trees are read, gh, and
# its token in $GH_TOKEN with the permission to read actions.
#
# Exit status: 0 with an answer, 2 for a usage error or when a pattern of the
# table names nothing in the commit.
set -eu

if [ $# -ne 0 ] || [ -z "${GITHUB_OUTPUT:-}" ]; then
    echo "usage, in a workflow: parts.sh" >&2
    exit 2
fi

# The runner that the jobs of the workflow name in runs-on. It is in the keys
# since furca-emu is made for it.
runner=ubuntu-24.04-arm

# In this order, each part follows those that it uses.
parts="emulator linker compiler-tests compiler library docc"

# Patterns as in .gitignore: /PATH names a file, /PATH/ a folder, and !/PATH/
# leaves out a folder of an earlier one. Texts, *.md and LICENSE, are never
# part of the files.
files_of() {
    case "$1" in
        emulator) echo "/emu/ !/emu/tests/ !/emu/fuzz/" ;;
        # seed/furca runs compile/furca-compile.
        linker) echo "/seed/ /link/ !/link/tests/ /compile/furca-compile" ;;
        compiler-tests | compiler) echo "/seed/ /link/ /compile/" ;;
        library) echo "/std/ /compile/furca-compile /compile/furca-assemble /link/furca-link" ;;
        docc) echo "/docc/ /std/ /seed/ /link/ !/link/tests/ /compile/ !/compile/tests/" ;;
    esac
}
uses_of() {
    case "$1" in
        emulator) ;;
        linker | compiler-tests | docc) echo "emulator" ;;
        compiler) echo "emulator linker" ;;
        library) echo "emulator linker compiler" ;;
    esac
}

keys=$(mktemp -d)
trap 'rm -rf "$keys"' EXIT

# The files of a part in the commit, one per line: mode, type, hash and name.
list() {
    set -f
    set -- $(files_of "$1")
    set +f
    included= excluded=
    for pattern in "$@"; do
        path=${pattern#!}
        path=${path#/}
        path=${path%/}
        git rev-parse --quiet --verify "HEAD:$path" > /dev/null ||
            { echo "parts: the commit has no $path, which the table names" >&2; return 1; }
        case "$pattern" in
            !*) excluded="$excluded $path/" ;;
            *) included="$included $path" ;;
        esac
    done
    git ls-tree -r HEAD -- $included > "$keys/tree" || return 1
    awk -F '\t' -v excluded="$excluded" '
        BEGIN { count = split(excluded, folders, " ") }
        $2 ~ /\.md$/ || $2 ~ /(^|\/)LICENSE$/ { next }
        { for (i = 1; i <= count; i++) if (index($2, folders[i]) == 1) next; print }' "$keys/tree"
}

for part in $parts; do
    list "$part" > "$keys/list" || exit 2
    {
        echo "$runner"
        cat "$keys/list"
        for used in $(uses_of "$part"); do cat "$keys/$used.key"; done
    } | git hash-object --stdin | cut -c 1-16 > "$keys/$part.key"
done

# The newest run of this repository that has the artifact, or nothing.
run_with() {
    gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$1&per_page=100" --jq '
        [.artifacts[] | select((.expired | not) and
            .workflow_run.head_repository_id == .workflow_run.repository_id)][0].workflow_run.id // empty'
}

look=yes
if [ "${GITHUB_EVENT_NAME:-}" = workflow_dispatch ]; then
    echo "Started by hand: all parts run."
    look=no
fi
for part in $parts; do
    : > "$keys/$part.run"
    [ "$look" = yes ] || continue
    run_with "$part-$(cat "$keys/$part.key")" > "$keys/$part.run" || {
        echo "::warning::Cannot look up the results of earlier runs: all parts run."
        look=no
    }
done
if [ "$look" = no ]; then
    for part in $parts; do : > "$keys/$part.run"; done
fi

json=
for part in $parts; do
    name=$part-$(cat "$keys/$part.key")
    run=$(cat "$keys/$part.run")
    set -f
    files=$(printf '%s\\n' $(files_of "$part") '!*.md' '!LICENSE')
    set +f
    json="$json${json:+, }\"$part\": {\"name\": \"$name\", \"run\": \"$run\", \"files\": \"$files\"}"
    if [ -n "$run" ]; then
        echo "::notice::$name passed in ${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/$run"
    else
        echo "$name has to run"
    fi
done
printf 'parts={%s}\n' "$json" >> "$GITHUB_OUTPUT"
