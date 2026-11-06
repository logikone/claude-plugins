#!/usr/bin/env bash
# Shared helpers for the jw-review tests. A test sources this file and never runs
# it alone. It builds on align-lib.sh: the assert harness, new_root, hier, and the
# issue builders come from there. This file adds the runner for jw-review.sh and
# the builders for review input.
#
# Fixture keys use the prefix PROJ. A key from another project uses OTHER.

REVIEW_TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$REVIEW_TESTS_DIR/align-lib.sh"
REVIEW="$PLUGIN_DIR/jw-review.sh"

# review ARGS...: run jw-review.sh with the project root. Sets OUT, ERR, and RC in
# the caller's shell. Stdin is empty, so a command that waits for input fails here
# instead of hanging.
review() {
  local errf
  errf=$(mktemp)
  OUT=$(CLAUDE_PROJECT_DIR="$WORK" bash "$REVIEW" "$@" 2>"$errf" </dev/null)
  RC=$?
  ERR=$(cat "$errf")
  rm -f "$errf"
}

# nlines TEXT: the number of non-empty lines in TEXT.
nlines() { printf '%s\n' "$1" | grep -c . || true; }

# prepared_with CONTAINERS_JSON CHILDREN_JSON: the input that prepare prints, with
# the two lists that probe selection reads. The types stay the standard ones.
prepared_with() {
  jq -nc --argjson t "$(types_json)" --argjson c "$1" --argjson k "$2" \
    '{types: $t, containers: $c, children: $k, recent_closed: [], probe: []}'
}

# open_containers FIRST LAST: open Epics PROJ-FIRST to PROJ-LAST, as a JSON array.
# Each has no parent, so none has an open child unless the caller adds one.
open_containers() {
  local n out=() first="$1" last="$2"
  for ((n = first; n <= last; n++)); do
    out+=("$(issue "PROJ-$n" Epic 1 indeterminate null)")
  done
  arr "${out[@]}"
}

# raw ISSUE_JSON: the issue as Jira returns it. Jira Cloud leaves out a parent that
# is null, so the parent key goes away.
raw() { printf '%s' "$1" | jq -c 'if .fields.parent == null then del(.fields.parent) else . end'; }

# wrap ISSUES_JSON: a whole search response, as searchJiraIssuesUsingJql returns it.
wrap() { jq -nc --argjson n "$1" '{issues: {nodes: $n, pageInfo: {hasNextPage: false}}}'; }

# save NAME JSON: write JSON to a file in the directory $T and print the path.
save() { printf '%s\n' "$2" > "$T/$1"; printf '%s' "$T/$1"; }

# --- Builders for check input ------------------------------------------------

# par KEY TYPE LEVEL CAT: FIELDS_JSON that sets a nested parent, with its status and
# type, as a search returns it.
par() {
  jq -nc --arg key "$1" --arg t "$2" --argjson l "$3" --arg c "$4" '
    {parent: {key: $key,
              fields: {summary: ("Summary of " + $key),
                       status: {name: ({new: "To Do", indeterminate: "In Progress", done: "Done"}[$c]),
                                statusCategory: {key: $c}},
                       issuetype: {name: $t, hierarchyLevel: $l}}}}'
}

# rissue KEY TYPE LEVEL CAT [EXTRA_FIELDS_JSON]: one complete record for check. The
# parent is null, so EXTRA sets one with par. Created and updated default to
# REVIEW_DAY, so no age rule fires until a test sets a date.
REVIEW_DAY=2026-11-06
# The default description holds every section, so no section rule fires until a test
# sets a description.
REVIEW_DESC=$'## Purpose\nP\n## Scope\nS\n## Out of scope\nO\n## Ends when\nE\n## KPIs\nK\n## Decisions\nD\n## Admission test\nA'
rissue() {
  local extra="${5:-}"
  [ -n "$extra" ] || extra='{}'
  issue "$1" "$2" "$3" "$4" null "$(jq -nc --argjson o "$extra" --arg d "${REVIEW_DAY}T00:00:00.000+0000" --arg desc "$REVIEW_DESC" \
    '{created: $d, updated: $d, assignee: null, description: $desc} + $o')"
}

# chk_input CONTAINERS CHILDREN [RECENT_CLOSED] [PROBE]: the input of check, with the
# standard types.
chk_input() {
  jq -nc --argjson t "$(types_json)" --argjson c "$1" --argjson k "$2" \
    --argjson r "${3:-[]}" --argjson p "${4:-[]}" \
    '{types: $t, containers: $c, children: $k, recent_closed: $r, probe: $p}'
}

# chk INPUT_JSON ARGS...: write the input to a file and run check at the pinned date.
# Sets OUT, ERR, and RC. The caller sets T and TODAY.
chk() {
  local input="$1"; shift
  printf '%s\n' "$input" > "$T/chk-input.json"
  review check --today "$TODAY" "$@" "$T/chk-input.json"
}

# codes_of KEY: the finding codes of one issue in the last report, as a sorted, comma-joined list.
codes_of() {
  printf '%s' "$OUT" | jq -r --arg k "$1" '[.findings[] | select(.key == $k) | .code] | sort | join(",")'
}
