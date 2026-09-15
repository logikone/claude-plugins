#!/bin/bash
# jw-gh-evidence.sh <issue-key>
#
# Looks up DoD evidence for jira-done: a merged PR for this issue. Two
# lookups, in order:
#
#   gh pr list --search "<issue-key>" --state merged --limit 1 ...
#   gh pr list --head "<current-branch>" --state merged --limit 1 ...
#
# The issue-key search runs first because a merged PR with auto-delete-branch
# enabled no longer has a source branch, so a --head lookup alone would miss
# it. The branch lookup is the fallback for a PR whose title never named the
# issue key.
#
# Exit codes:
#   0  merged PR found — stdout is its {number,title,url} as compact JSON
#   1  gh ran fine, no merged PR either way — the issue is not yet Done
#   2  gh is missing, unauthenticated, or the call itself failed — NOT the
#      same as exit 1. An absent or broken gh produces the same empty
#      output as a genuine no-merged-PR result, and the two mean opposite
#      things. A caller must report "could not check" on exit 2, never
#      "no merged PR found".
set -uo pipefail
SCRIPT_NAME="jw-gh-evidence.sh"

[ $# -eq 1 ] || { echo "usage: $SCRIPT_NAME <issue-key>" >&2; exit 2; }
key="$1"

command -v gh >/dev/null 2>&1 || { echo "$SCRIPT_NAME: gh not installed" >&2; exit 2; }

_search() {
  gh pr list "$@" --state merged --limit 1 --json number,title,url 2>&1
}

out=$(_search --search "$key")
rc=$?
[ $rc -eq 0 ] || { echo "$SCRIPT_NAME: gh pr list --search failed: $out" >&2; exit 2; }
if [ "$(jq 'length' <<<"$out" 2>/dev/null)" = "1" ]; then
  jq -c '.[0]' <<<"$out"
  exit 0
fi

# The branch fallback only makes sense inside a git repo with a checked-out
# branch. Neither condition holding is not a gh failure — skip straight to
# "no merged PR found" instead of reporting exit 2 over a missing branch.
if git rev-parse --show-toplevel >/dev/null 2>&1; then
  branch=$(git branch --show-current 2>/dev/null)
  if [ -n "$branch" ]; then
    out=$(_search --head "$branch")
    rc=$?
    [ $rc -eq 0 ] || { echo "$SCRIPT_NAME: gh pr list --head failed: $out" >&2; exit 2; }
    if [ "$(jq 'length' <<<"$out" 2>/dev/null)" = "1" ]; then
      jq -c '.[0]' <<<"$out"
      exit 0
    fi
  fi
fi

exit 1
