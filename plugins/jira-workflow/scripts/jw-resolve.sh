#!/bin/bash
# jw-resolve.sh <project> <issue-type> [--no-sprint] [--no-epic]
#
# Bundles the resolution calls jira-start, jira-groom, and jira-sprint-plan
# each make separately (points-scale, points-field, epic_link field,
# sprint-field) into one JSON object, so a skill spends one call instead of
# three or four before its first live Jira fetch.
#
# Output:
#   {
#     "points_scale": "fibonacci",
#     "points_field": {"field_id":"...","field_name":"...","type":"number"},
#     "epic_link_field": {"field_id":"customfield_10014"},
#     "sprint_field": null
#   }
#
# A JSON object (even {"field_id":null}) means resolved: either a real field
# id or a confirmed absence recorded by an earlier `jw-cache.sh field put`.
# A bare JSON null means unresolved — a cache miss, not a confirmed absence.
# Go discover it live (see references/helper-scripts.md) and record what you
# find with jw-cache.sh; never treat a bare null as "this project has none".
#
# points_scale always resolves — jw-config.sh's ladder always has a default
# to fall back to — so that key is never null.
#
# --no-sprint / --no-epic skip resolving that field (it comes back null)
# when the caller's run has no sprint step, or the epic criterion is off for
# this type — the same skip a skill already makes before calling jw-cache.sh
# directly.
#
# Exit codes: 0 once the arguments and the config parse. 2 usage error, or a
# config file that is not a JSON object (jw-config.sh names the file).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE="$SCRIPT_DIR/jw-cache.sh"
CONFIG="$SCRIPT_DIR/jw-config.sh"

[ $# -ge 2 ] || {
  echo "usage: jw-resolve.sh <project> <issue-type> [--no-sprint] [--no-epic]" >&2
  exit 2
}
project="$1"; type="$2"; shift 2

want_sprint=1
want_epic=1
while [ $# -gt 0 ]; do
  case "$1" in
    --no-sprint) want_sprint=0; shift ;;
    --no-epic) want_epic=0; shift ;;
    *) echo "jw-resolve.sh: unknown flag $1" >&2; exit 2 ;;
  esac
done

scale=$(bash "$CONFIG" points-scale "$type" "$project")

points_field=$(bash "$CACHE" points-field get "$project" "$type" 2>/dev/null) || points_field=""

epic_field=""
if [ "$want_epic" -eq 1 ]; then
  epic_field=$(bash "$CACHE" field get "$project" "$type" epic_link 2>/dev/null) || epic_field=""
fi

sprint_field=""
if [ "$want_sprint" -eq 1 ]; then
  sprint_field=$(bash "$CACHE" sprint-field get "$project" 2>/dev/null) || sprint_field=""
fi

jq -n \
  --arg scale "$scale" \
  --argjson points_field "${points_field:-null}" \
  --argjson epic_link_field "${epic_field:-null}" \
  --argjson sprint_field "${sprint_field:-null}" \
  '{
    points_scale: $scale,
    points_field: $points_field,
    epic_link_field: $epic_link_field,
    sprint_field: $sprint_field
  }'
