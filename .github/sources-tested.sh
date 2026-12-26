#!/bin/sh
# Tells a workflow whether its sources were tested before: whether an earlier
# successful run of the same workflow, on any branch, had the same sources.
# The workflow then has nothing to compile.
#
#   .github/sources-tested.sh WORKFLOW PATH...
#
# WORKFLOW is the file name of the workflow, such as linker.yml. The PATHs
# are the folders and files with its sources; *.md and LICENSE in them do not
# count, and the path filters of the workflows leave them out too. The
# compiler workflow does this for each of its parts, with parts.sh.
#
# The path filters keep a push without changed sources from starting a run,
# but they compare with the last push to the same branch only. A merge of a
# tested branch to main therefore starts a run, and this script ends it.
#
# Writes tested=true or tested=false to $GITHUB_OUTPUT. The answer is false
# for a run that was started by hand, so that there is a way to test the same
# sources again, and when the earlier runs cannot be looked up, as in Forgejo
# and Gitea Actions. Runs for pull requests do not count as earlier runs:
# they test a merge with the target branch, not the commit that they name.
#
# Needs a checkout of the commit, gh, and its token in $GH_TOKEN with the
# permission to read actions. Do not run it in a clone for work: it may
# fetch commits without their history and files.
#
# Exit status: 0 with an answer, 2 for a usage error.
set -eu

if [ $# -lt 2 ] || [ -z "${GITHUB_OUTPUT:-}" ]; then
    echo "usage, in a workflow: sources-tested.sh WORKFLOW PATH..." >&2
    exit 2
fi
workflow=$1
shift
for path in "$@"; do
    # Without this check, a typing error would hide the changes of a folder.
    git rev-parse --quiet --verify "HEAD:$path" > /dev/null ||
        { echo "sources-tested: the commit has no $path" >&2; exit 2; }
done

answer() {
    echo "$2"
    echo "tested=$1" >> "$GITHUB_OUTPUT"
    exit 0
}

# One hash for the names, modes and contents of the sources of a commit. Git
# keeps a hash of each file in its trees, so this reads no file.
sources_of() {
    commit=$1
    shift
    files=$(git ls-tree -r "$commit" -- "$@") || return 1
    printf '%s\n' "$files" | grep -v -E '(\.md|/LICENSE)$' | git hash-object --stdin
}

[ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ] ||
    answer false "Started by hand: tests the sources in any case."

sources=$(sources_of HEAD "$@")
runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?status=success&per_page=100" \
    --jq '.workflow_runs[] | select(.event == "push" or .event == "workflow_dispatch") | "\(.head_sha) \(.html_url)"') ||
    answer false "Cannot look up the earlier runs: tests the sources."

# The newest 20 commits that passed; each costs a fetch of about a second.
passed=$(printf '%s\n' "$runs" | awk 'NF && !seen[$1]++' | head -n 20)
while read -r commit url; do
    [ -n "$commit" ] || continue
    git fetch --quiet --depth=1 --filter=blob:none origin "$commit" < /dev/null || continue
    if [ "$(sources_of "$commit" "$@")" = "$sources" ]; then
        answer true "::notice::Nothing to compile: the same sources passed in $url"
    fi
done <<END
$passed
END
answer false "No earlier run passed with these sources: tests them."
