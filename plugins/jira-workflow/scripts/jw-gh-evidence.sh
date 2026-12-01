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
# Set JW_GH_KEY_ONLY=1 when the checked-out branch cannot identify the issue.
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

# stderr goes to a file, not into the answer. A warning that gh prints on
# success must not corrupt the JSON on stdout.
_ERR=$(mktemp)
trap 'rm -f "$_ERR"' EXIT

_search() {
  gh pr list "$@" --state merged --limit 1 --json number,title,url 2>"$_ERR"
}

# Runs one lookup. Prints the PR JSON and returns 0 when it found one, returns
# 1 when it found none, and exits 2 when gh failed or answered with something
# that is not a JSON array. $1 names the lookup for the error message.
_lookup() {
  local what="$1"; shift
  local out rc count
  out=$(_search "$@")
  rc=$?
  [ $rc -eq 0 ] || { echo "$SCRIPT_NAME: gh pr list $what failed: $(cat "$_ERR")" >&2; exit 2; }
  count=$(jq 'if type == "array" then length else error("not an array") end' <<<"$out" 2>/dev/null) \
    || { echo "$SCRIPT_NAME: gh pr list $what did not return a JSON array: $out" >&2; exit 2; }
  [ "$count" = "1" ] || return 1
  jq -c '.[0]' <<<"$out"
}

_lookup search --search "$key" && exit 0
[[ ${JW_GH_KEY_ONLY:-0} == 1 ]] && exit 1

# The branch fallback only makes sense inside a git repo with a checked-out
# branch. Neither condition holding is not a gh failure — skip straight to
# "no merged PR found" instead of reporting exit 2 over a missing branch.
if git rev-parse --show-toplevel >/dev/null 2>&1; then
  branch=$(git branch --show-current 2>/dev/null)
  if [ -n "$branch" ]; then
    _lookup head --head "$branch" && exit 0
  fi
fi

exit 1
