#!/usr/bin/env bash
# Tests for jw-review.sh queries and pages: the fetch plan of the hierarchy
# review. The plan is exact text that a subagent runs as written, so each case
# pins the JQL, the field list, and the line count. The data itself comes later.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# types_file NAME JSON: write the types to a file in the temp directory.
types_file() { printf '%s\n' "$2" > "$T/$1"; printf '%s' "$T/$1"; }
TYPES_F=$(types_file types.json "$(jq -nc --argjson t "$(types_json)" '{issueTypes: $t}')")

CONTAINER_LIST='"Epic", "Project", "Program", "Strategic Initiative"'

# line_of NAME KIND: the one line of OUT for a query name and kind.
line_of() { printf '%s\n' "$OUT" | jq -c --arg n "$1" --arg k "$2" 'select(.name == $n and .kind == $k)'; }

# --- queries --types ---------------------------------------------------------

review queries --types "$TYPES_F"
assert_eq "0" "$RC" "queries exits 0 for the standard types"
assert_eq "6" "$(nlines "$OUT")" "the plan has 6 lines: a pages line and a count line for 3 queries"
assert_eq "containers children recent-closed" \
  "$(printf '%s\n' "$OUT" | jq -r '.name' | awk '!s[$0]++' | tr '\n' ' ' | sed 's/ $//')" \
  "the queries are containers, children, and recent-closed, in that order"
assert_eq "count pages" \
  "$(printf '%s\n' "$OUT" | jq -r 'select(.name == "children") | .kind' | tr '\n' ' ' | sed 's/ $//')" \
  "a query lists its count line before its pages line, so the count can set the page bound"

assert_eq "project = \"PROJ\" AND issuetype in ($CONTAINER_LIST) AND statusCategory != Done ORDER BY key ASC" \
  "$(line_of containers pages | jq -r '.jql')" "containers: open issues of every type at level 1 or more, in level order"
assert_eq "project = \"PROJ\" AND issuetype not in ($CONTAINER_LIST) AND statusCategory != Done ORDER BY key ASC" \
  "$(line_of children pages | jq -r '.jql')" "children: open issues of every other type"
assert_eq "project = \"PROJ\" AND issuetype not in ($CONTAINER_LIST) AND statusCategory = Done AND resolved >= -90d AND parent is not EMPTY ORDER BY key ASC" \
  "$(line_of recent-closed pages | jq -r '.jql')" "recent-closed: closed issues below Epic level, resolved in the last 90 days, with a parent"
assert_eq "$(line_of containers pages | jq -r '.jql')" "$(line_of containers count | jq -r '.jql')" \
  "a count line holds the same JQL as its pages line"

assert_eq '["summary","status","issuetype","parent","labels","priority","assignee","description","created","updated"]' \
  "$(line_of containers pages | jq -c '.fields')" "containers fields"
assert_eq '["summary","status","issuetype","parent","labels","created","updated"]' \
  "$(line_of children pages | jq -c '.fields')" "children fields"
assert_eq '["parent","updated"]' "$(line_of recent-closed pages | jq -c '.fields')" "recent-closed fields"

assert_eq "searchJiraIssuesUsingJql/50" \
  "$(printf '%s\n' "$OUT" | jq -r '"\(.tool)/\(.maxResults)"' | sort -u | tr '\n' ' ' | sed 's/ $//')" \
  "every line names the search tool and a page size of 50"
assert_eq "3/0" \
  "$(printf '%s\n' "$OUT" | jq -s -r '"\(map(select(.kind == "count" and .searchResultMode == "count")) | length)/\(map(select(.kind == "pages" and has("searchResultMode"))) | length)"')" \
  "only a count line carries searchResultMode count"
assert_eq "containers-{page}.json containers-count.json" \
  "$(printf '%s %s' "$(line_of containers pages | jq -r '.save')" "$(line_of containers count | jq -r '.save')")" \
  "save names a file for each page and a file for the count"

# Each line is compact JSON with sorted keys, so the bytes never depend on how the object was built.
assert_eq "$(printf '%s\n' "$OUT" | jq -S -c .)" "$OUT" "the plan prints compact JSON with sorted keys"

review queries --types "$TYPES_F"
FIRST="$OUT"
review queries --types "$TYPES_F"
assert_eq "$FIRST" "$OUT" "the same input gives the same bytes"

# --- the project -------------------------------------------------------------

review queries --types "$TYPES_F" --project OTHER
assert_eq "project = \"OTHER\"" "$(printf '%s\n' "$OUT" | jq -r '.jql' | grep -o 'project = "OTHER"' | sort -u)" \
  "--project names the project"
assert_eq "0" "$(printf '%s\n' "$OUT" | jq -r '.jql' | grep -c 'project = "PROJ"' || true)" \
  "--project replaces the default project in every query"
review queries --types "$TYPES_F" --project 'A"B'
assert_eq "2" "$RC" "a project key with a quote exits 2"
review queries --types "$TYPES_F" --project 'proj-1'
assert_eq "2" "$RC" "a project key that is not a Jira key exits 2"

# --- the settings ------------------------------------------------------------

hier '{"anchor_type":"Program","review":{"stale_days":30}}'
review queries --types "$TYPES_F"
assert_eq "resolved >= -30d" "$(line_of recent-closed pages | jq -r '.jql' | grep -o 'resolved >= -[0-9]*d')" \
  "recent-closed follows hierarchy.review.stale_days"
new_root

# --- the types ---------------------------------------------------------------

BARE_F=$(types_file bare.json "$(types_json)")
review queries --types "$BARE_F"
assert_eq "0/6" "$RC/$(nlines "$OUT")" "a bare array of types works as well as an issueTypes object"

QUOTE_F=$(types_file quote.json '[{"name":"Epic","hierarchyLevel":1},{"name":"Big \"Rock\"","hierarchyLevel":2},{"name":"Story","hierarchyLevel":0}]')
review queries --types "$QUOTE_F"
assert_eq 'issuetype in ("Epic", "Big \"Rock\"")' \
  "$(line_of containers pages | jq -r '.jql' | grep -o 'issuetype in ([^)]*)')" \
  "a quote in a type name is escaped in the JQL"

STR_F=$(types_file strlevel.json '[{"name":"Epic","hierarchyLevel":"1"},{"name":"Project","hierarchyLevel":"2"},{"name":"Story","hierarchyLevel":"0"}]')
review queries --types "$STR_F"
assert_eq 'issuetype in ("Epic", "Project")' \
  "$(line_of containers pages | jq -r '.jql' | grep -o 'issuetype in ([^)]*)')" \
  "a level written as a string counts"

NOHIGH_F=$(types_file nohigh.json '[{"name":"Epic","hierarchyLevel":1},{"name":"Story","hierarchyLevel":0},{"name":"Sub-task","hierarchyLevel":-1}]')
review queries --types "$NOHIGH_F"
assert_eq '0/{"applies":false}' "$RC/$OUT" "a site with no type above the Epic level prints applies false, and nothing else"

NOLEVEL_F=$(types_file nolevel.json '[{"name":"Epic","hierarchyLevel":1},{"name":"Story"}]')
review queries --types "$NOLEVEL_F"
assert_eq "2" "$RC" "a type with no hierarchyLevel exits 2"
assert_eq "jw-review.sh: every entry in types needs a name and a hierarchyLevel" "$ERR" "the message says what is missing"

# --- usage errors ------------------------------------------------------------

review queries
assert_eq "2" "$RC" "queries with no flag exits 2"
review queries --types
assert_eq "2" "$RC" "--types with no file exits 2"
review queries --types "$TYPES_F" --types "$TYPES_F"
assert_eq "2" "$RC" "--types twice exits 2"
review queries --types "$TYPES_F" --bogus
assert_eq "2" "$RC" "an unknown flag exits 2"
review queries --types "$T/absent.json"
assert_eq "2" "$RC" "an unreadable types file exits 2"
printf 'not json' > "$T/bad.json"
review queries --types "$T/bad.json"
assert_eq "2" "$RC" "a types file that is not JSON exits 2"
: > "$T/empty.json"
review queries --types "$T/empty.json"
assert_eq "2" "$RC" "an empty types file exits 2"
review queries --types "$TYPES_F" --probe-from "$T/types.json"
assert_eq "2" "$RC" "--types and --probe-from together exit 2"
review bogus
assert_eq "2" "$RC" "an unknown command exits 2"
review
assert_eq "2" "$RC" "no command exits 2"

# --- queries --probe-from ----------------------------------------------------

# 250 empty containers give 3 probe queries: 100, 100, and 50 keys.
P250=$(types_file p250.json "$(prepared_with "$(open_containers 1 250)" '[]')")
review queries --probe-from "$P250"
assert_eq "0/6" "$RC/$(nlines "$OUT")" "250 empty containers give 3 probe queries, 6 lines"
assert_eq "probe-1 probe-2 probe-3" \
  "$(printf '%s\n' "$OUT" | jq -r '.name' | awk '!s[$0]++' | tr '\n' ' ' | sed 's/ $//')" "the probe queries are numbered from 1"
assert_eq "100/100/50" \
  "$(for n in 1 2 3; do line_of "probe-$n" pages | jq -r '.jql' | grep -o 'PROJ-[0-9]*' | wc -l | tr -d ' '; done | tr '\n' '/' | sed 's|/$||')" \
  "each probe query holds at most 100 container keys"
assert_eq "parent in (PROJ-1, PROJ-2, PROJ-3" "$(line_of probe-1 pages | jq -r '.jql' | cut -c1-33)" \
  "probe keys are in key order, by number and not by text"
assert_eq "parent in (PROJ-1, PROJ-2) ORDER BY key ASC" \
  "$(review queries --probe-from "$(types_file p2.json "$(prepared_with "$(open_containers 1 2)" '[]')")"; line_of probe-1 pages | jq -r '.jql')" \
  "a probe query asks for every child of those containers, whatever its project or status"
assert_eq '["parent","updated","status"]' "$(line_of probe-2 pages | jq -c '.fields')" "probe fields carry the status of each child"
assert_eq "count/pages" "$(printf '%s\n' "$OUT" | jq -r 'select(.name == "probe-3") | .kind' | tr '\n' '/' | sed 's|/$||')" \
  "a probe query lists its count line first"
assert_eq "probe-3-count.json" "$(line_of probe-3 count | jq -r '.save')" "a probe count has its own file name"

P100=$(types_file p100.json "$(prepared_with "$(open_containers 1 100)" '[]')")
review queries --probe-from "$P100"
assert_eq "2" "$(nlines "$OUT")" "100 empty containers fit one probe query"
P101=$(types_file p101.json "$(prepared_with "$(open_containers 1 101)" '[]')")
review queries --probe-from "$P101"
assert_eq "4" "$(nlines "$OUT")" "101 empty containers need two probe queries"

# A container with an open child is not probed. The child can be a story or another container.
STORY=$(issue PROJ-300 Story 0 new PROJ-1)
SUBEPIC=$(issue PROJ-301 Epic 1 new PROJ-2)
PMIX=$(types_file pmix.json "$(prepared_with "$(arr "$(issue PROJ-1 Epic 1 new null)" "$(issue PROJ-2 Project 2 new null)" "$SUBEPIC" "$(issue PROJ-3 Epic 1 new null)")" "$(arr "$STORY")")")
review queries --probe-from "$PMIX"
assert_eq "parent in (PROJ-3, PROJ-301)" "$(line_of probe-1 pages | jq -r '.jql' | grep -o 'parent in ([^)]*)')" \
  "an open story or an open container under a container counts as an open child"

PNONE=$(types_file pnone.json "$(prepared_with "$(arr "$(issue PROJ-1 Epic 1 new null)")" "$(arr "$STORY")")")
review queries --probe-from "$PNONE"
assert_eq "0/0" "$RC/$(nlines "$OUT")" "no empty container gives no output and exit 0"
PNOC=$(types_file pnoc.json "$(prepared_with '[]' '[]')")
review queries --probe-from "$PNOC"
assert_eq "0/0" "$RC/$(nlines "$OUT")" "no container at all gives no output and exit 0"

printf '{"types":[],"children":[]}' > "$T/nocont.json"
review queries --probe-from "$T/nocont.json"
assert_eq "2" "$RC" "a prepared input with no containers key exits 2"
review queries --probe-from "$T/absent.json"
assert_eq "2" "$RC" "an unreadable prepared input exits 2"
review queries --probe-from
assert_eq "2" "$RC" "--probe-from with no file exits 2"

# --- pages -------------------------------------------------------------------

# page_bound N: the page bound that pages prints for the count N.
page_bound() { review pages "$1"; printf '%s' "$OUT"; }
assert_eq "2" "$(page_bound 0)" "pages 0 is 2"
assert_eq "3" "$(page_bound 1)" "pages 1 is 3"
assert_eq "3" "$(page_bound 50)" "pages 50 is 3"
assert_eq "4" "$(page_bound 51)" "pages 51 is 4"
assert_eq "22" "$(page_bound 1000)" "pages 1000 is 22"
assert_eq "3" "$(page_bound 08)" "pages 08 reads as decimal"
assert_eq "20002" "$(page_bound 1000000)" "pages 1000000 is 20002"
for bad in x -1 1.5 '' 1234567890123; do
  review pages "$bad"
  assert_eq "2" "$RC" "pages '$bad' exits 2"
done
review pages
assert_eq "2" "$RC" "pages with no count exits 2"
review pages 1 2
assert_eq "2" "$RC" "pages with two counts exits 2"

align_finish
