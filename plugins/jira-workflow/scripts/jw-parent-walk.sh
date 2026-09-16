#!/bin/bash
# jw-parent-walk.sh <key> <status> [--no-walk]
#
# Bundles the cache half of jira-done Step 3.5 into one call: record this
# issue's own close, then read or advance its parent's cached child-status
# map. Step 3.5 used to run set-status, then get, then (when a parent
# exists) set-child-status, then get again — four jw-cache.sh calls for the
# common case. This script runs the same four and returns one verdict.
#
# The live-Jira half stays the caller's job: resolving an unknown parent
# (epic-link field, getJiraIssue), filling in a sibling this session never
# touched (JQL), and reading the parent's own DoD in prose. A shell script
# cannot make an MCP tool call, so those steps still belong to the skill.
#
# Usage:
#   jw-parent-walk.sh <key> <status>            Record the close, advance the walk
#   jw-parent-walk.sh <key> <status> --no-walk  Record the close only — the epic
#                                                criterion is off for this type
#
# Output, one JSON object:
#   {"walked": false}
#     --no-walk was given. Nothing beyond set-status ran.
#   {"resolved": false, "need": "parent-lookup", "key": "<key>"}
#     This issue's parent is unknown. Resolve it live and record it with
#     `jw-cache.sh issue set-parent`, then call this script again — set-status
#     is a patch, so re-running it is safe.
#   {"resolved": true, "parent": null}
#     This issue has no parent. Stop the walk here.
#   {"resolved": true, "parent": "<parent-key>", "parent_cached": <bool>,
#    "children": {...}, "all_known_done": <bool>}
#     parent_cached reports whether the parent already had a cache record
#     BEFORE this call wrote to it. false means the cache cannot yet vouch
#     for completeness — a JQL fill is still needed even when
#     all_known_done reads true. all_known_done is true only when every
#     cached child (including this one) reads the literal status "Done".
#     Neither field says the parent itself is done — fetch the parent and
#     read its own DoD in prose before offering to close it.
#
# Exit codes: 0 always, once arguments parse. 2 usage error.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE="$SCRIPT_DIR/jw-cache.sh"

[ $# -ge 2 ] || {
  echo "usage: jw-parent-walk.sh <key> <status> [--no-walk]" >&2
  exit 2
}
key="$1"; status="$2"; shift 2

no_walk=0
while [ $# -gt 0 ]; do
  case "$1" in
    --no-walk) no_walk=1; shift ;;
    *) echo "jw-parent-walk.sh: unknown flag $1" >&2; exit 2 ;;
  esac
done

bash "$CACHE" issue set-status "$key" "$status" >/dev/null

if [ "$no_walk" -eq 1 ]; then
  jq -n '{walked: false}'
  exit 0
fi

record=$(bash "$CACHE" issue get "$key" 2>/dev/null) || record=""

if [ -z "$record" ] || ! jq -e 'has("parent")' >/dev/null 2>&1 <<< "$record"; then
  jq -n --arg k "$key" '{resolved: false, need: "parent-lookup", key: $k}'
  exit 0
fi

parent=$(jq -r '.parent' <<< "$record")

if [ "$parent" = "null" ]; then
  jq -n '{resolved: true, parent: null}'
  exit 0
fi

# Snapshot the parent's cache state BEFORE set-child-status, which upserts a
# missing record — reading after the write could never observe a miss.
parent_before=$(bash "$CACHE" issue get "$parent" 2>/dev/null) || parent_before=""
parent_cached=false
[ -n "$parent_before" ] && parent_cached=true

bash "$CACHE" issue set-child-status "$parent" "$key" "$status" >/dev/null

parent_after=$(bash "$CACHE" issue get "$parent")
children=$(jq -c '.children // {}' <<< "$parent_after")
all_known_done=$(jq '[.[]] | all(. == "Done")' <<< "$children")

jq -n \
  --arg parent "$parent" \
  --argjson parent_cached "$parent_cached" \
  --argjson children "$children" \
  --argjson all_known_done "$all_known_done" \
  '{resolved: true, parent: $parent, parent_cached: $parent_cached,
    children: $children, all_known_done: $all_known_done}'
