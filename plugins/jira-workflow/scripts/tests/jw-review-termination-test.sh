#!/usr/bin/env bash
# Tests for the rules that make every step of the hierarchy review end. paginate stops a
# fetch that does not end, and a scale run shows that no rule takes time that grows with
# the square of the input. A stop is loud: exit 3, a name on stdout, and one line on
# stderr that names the state file. A stop never turns into a smaller report.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

TODAY=2026-11-06
new_root
hier '{"anchor_type":"Program"}'
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# page FIRST COUNT HAS_NEXT CURSOR: a search response with COUNT issues from PROJ-FIRST.
page() {
  jq -nc --argjson f "$1" --argjson n "$2" --argjson h "$3" --arg c "$4" '
    {issues: {nodes: [range($f; $f + $n) | {key: "PROJ-\(.)", fields: {summary: "S"}}],
              pageInfo: ({hasNextPage: $h} + (if $c == "" then {} else {endCursor: $c} end))}}'
}

# pg STATE PAGE_JSON [ARGS...]: run paginate on one page. Sets OUT, ERR, and RC.
pg() {
  local state="$1" body="$2"; shift 2
  printf '%s\n' "$body" > "$T/page.json"
  review paginate --state "$T/$state" "$@" "$T/page.json"
}

# --- A normal run ---------------------------------------------------------------------------------

pg s1 "$(page 1 50 true c1)" --expect-count 60
assert_eq "0" "$RC" "the first page of a normal run exits 0"
assert_jq "it reports the next cursor, the page count, and the bound" "$OUT" \
  '. == {done: false, cursor: "c1", pages: 1, bound: 4}'
assert_jq "the state file holds the count, the keys, and the cursors" "$(cat "$T/s1")" \
  '.pages == 1 and (.seen | length) == 50 and .cursors == ["c1"]'
pg s1 "$(page 51 10 false '')" --expect-count 60
assert_eq "0" "$RC" "the last page exits 0"
assert_jq "the run is done" "$OUT" '. == {done: true, cursor: null, pages: 2, bound: 4}'
assert_jq "the state file keeps the count across calls" "$(cat "$T/s1")" '.pages == 2 and (.seen | length) == 60'

# A last page that adds no key is not an error.
pg s2 "$(page 1 5 true c1)"
pg s2 "$(page 1 5 false '')"
assert_eq "0" "$RC" "a last page that adds no key is not an error"
assert_jq "and it has no bound when no count was given" "$OUT" '.done == true and .bound == null'
pg s3 "$(page 1 0 false '')"
assert_jq "an empty first page with no next page is done" "$OUT" '.done == true and .pages == 1'

# --- cursor_repeat -------------------------------------------------------------------------------------

pg s4 "$(page 1 50 true c1)"
pg s4 "$(page 51 50 true c1)"
assert_eq "3" "$RC" "a cursor that comes back exits 3"
assert_jq "stdout names the error" "$OUT" '.error == "cursor_repeat" and .pages == 2'
case "$ERR" in
  "jw-review.sh: cursor_repeat: $T/s4: "*) NAMED=yes ;;
  *) NAMED="$ERR" ;;
esac
assert_eq "yes" "$NAMED" "one line on stderr names the error and the state file"
assert_eq "1" "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" "that line is the only line"

# --- no_new_keys ---------------------------------------------------------------------------------------

pg s5 "$(page 1 50 true c1)"
pg s5 "$(page 1 50 true c2)"
assert_eq "3" "$RC" "a page with no new key and a next page exits 3"
assert_jq "stdout names the error" "$OUT" '.error == "no_new_keys"'
pg s6 "$(page 1 0 true c1)"
assert_eq "3" "$RC" "an empty page that promises a next page exits 3"
pg s7 "$(page 1 50 true c1)"
pg s7 "$(page 40 20 true c2)"
assert_eq "0" "$RC" "a page with some new keys is fine"

# --- page_bound ------------------------------------------------------------------------------------------

# The count 50 gives a bound of 3 pages.
for i in 1 2 3; do pg s8 "$(page $((i * 100)) 5 true "c$i")" --expect-count 50; done
assert_eq "0" "$RC" "three pages are within a bound of 3"
pg s8 "$(page 900 5 true c4)" --expect-count 50
assert_eq "3" "$RC" "the fourth page passes a bound of 3"
assert_jq "stdout names the error, the page count, and the bound" "$OUT" '.error == "page_bound" and .pages == 4 and .bound == 3'
case "$ERR" in
  "jw-review.sh: page_bound: $T/s8: "*) NAMED=yes ;;
  *) NAMED="$ERR" ;;
esac
assert_eq "yes" "$NAMED" "the page_bound line names the state file"
pg s9 "$(page 1 5 true c1)" --expect-count 0
pg s9 "$(page 100 5 true c2)" --expect-count 0
assert_jq "a count of 0 gives a bound of 2" "$OUT" '.bound == 2 and .pages == 2 and (has("error") | not)'
pg s9 "$(page 200 5 true c3)" --expect-count 0
assert_eq "3" "$RC" "a count of 0 allows two pages"
pg s10 "$(page 1 5 true c1)" --expect-count 51
assert_jq "a count of 51 gives a bound of 4" "$OUT" '.bound == 4'

# --- Bad calls --------------------------------------------------------------------------------------------

printf 'not json' > "$T/page.json"
review paginate --state "$T/s11" "$T/page.json"
assert_eq "2/jw-review.sh: $T/page.json is not valid JSON" "$RC/$ERR" "a page that is not JSON exits 2"
assert_eq "no" "$([ -e "$T/s11" ] && echo yes || echo no)" "and it leaves no state file"
: > "$T/page.json"
review paginate --state "$T/s11" "$T/page.json"
assert_eq "2/jw-review.sh: $T/page.json is empty" "$RC/$ERR" "an empty page exits 2"
review paginate --state "$T/s11" "$T/absent.json"
assert_eq "2/jw-review.sh: cannot read $T/absent.json" "$RC/$ERR" "an unreadable page exits 2"
pg s12 '{"unrelated": 1}'
assert_eq "2/jw-review.sh: the page must be a search response or a nodes object" "$RC/$ERR" "a page with no issues exits 2"
pg s12 '{"issues":{"nodes":[{"key":"PROJ-1"}]}}'
assert_eq "2/jw-review.sh: the page has no pageInfo.hasNextPage" "$RC/$ERR" "a page with no pageInfo exits 2"
pg s12 '{"issues":{"nodes":[{"key":"PROJ-1"}],"pageInfo":{"hasNextPage":true}}}'
assert_eq "2/jw-review.sh: the page promises a next page but has no endCursor" "$RC/$ERR" "a next page with no cursor exits 2"
pg s12 '{"issues":{"nodes":[{"summary":"x"}],"pageInfo":{"hasNextPage":false}}}'
assert_eq "2/jw-review.sh: a node on the page has no key" "$RC/$ERR" "a node with no key exits 2"
pg s12 '{"nodes":[{"key":"PROJ-1"}],"pageInfo":{"hasNextPage":false}}'
assert_eq "0" "$RC" "a nodes object with pageInfo beside it is a page too"
printf 'not json' > "$T/bad-state"
pg bad-state "$(page 1 5 false '')"
assert_eq "2/jw-review.sh: $T/bad-state is not valid JSON" "$RC/$ERR" "a state file that is not JSON exits 2"
printf '{"pages":"x"}' > "$T/odd-state"
pg odd-state "$(page 1 5 false '')"
assert_eq "2/jw-review.sh: the state file is not a paginate state" "$RC/$ERR" "a state file of the wrong shape exits 2"
review paginate "$T/page.json"
assert_eq "2/jw-review.sh: paginate needs --state FILE" "$RC/$ERR" "paginate with no --state exits 2"
review paginate --state "$T/s13"
assert_eq "2/jw-review.sh: paginate needs a page file" "$RC/$ERR" "paginate with no page exits 2"
review paginate --state "$T/s13" --expect-count x "$T/page.json"
assert_eq "2" "$RC" "an --expect-count that is not a number exits 2"
review paginate --state "$T/s13" --bogus "$T/page.json"
assert_eq "2" "$RC" "an unknown flag exits 2"
review paginate --state "$T/s13" "$T/page.json" "$T/page.json"
assert_eq "2" "$RC" "two page files exit 2"

# --- Scale ----------------------------------------------------------------------------------------------------
# 5000 open issues and 500 containers. Each command must finish in 10 seconds. A rule whose
# cost grows with the square of the input would not.

nested() {
  jq -nc --argjson k "$1" --argjson l "$2" --arg t "$3" \
    '{key: "PROJ-\($k)", fields: {status: {name: "In Progress", statusCategory: {key: "indeterminate"}}, issuetype: {name: $t, hierarchyLevel: $l}}}'
}
jq -nc '
  def st($c): {name: (if $c == "done" then "Done" else "In Progress" end), statusCategory: {key: $c}};
  def par($k; $t; $l): {key: "PROJ-\($k)", fields: {status: st("indeterminate"), issuetype: {name: $t, hierarchyLevel: $l}}};
  def cont($k; $t; $l; $p): {key: "PROJ-\($k)", fields: {summary: "Container \($k)", status: st("indeterminate"),
      issuetype: {name: $t, hierarchyLevel: $l}, parent: $p, labels: [], priority: null, assignee: null,
      description: (if $k % 3 == 0 then null else "## Purpose\nP\n## Scope\nS\n## Out of scope\nO\n## Ends when\nE" end),
      created: "2026-10-01T00:00:00.000+0000", updated: "2026-10-20T00:00:00.000+0000"}};
  {issues: {nodes: ([range(1; 101) as $k | cont($k; "Project"; 2; null)]
                    + [range(101; 501) as $k | cont($k; "Epic"; 1; par(($k % 100) + 1; "Project"; 2))]),
            pageInfo: {hasNextPage: false}}}' > "$T/big-containers.json"
jq -nc '
  def st($c): {name: (if $c == "done" then "Done" else "To Do" end), statusCategory: {key: $c}};
  def par($k): {key: "PROJ-\($k)", fields: {status: {name: "In Progress", statusCategory: {key: "indeterminate"}},
                                           issuetype: {name: "Epic", hierarchyLevel: 1}}};
  {issues: {nodes: [range(1001; 6001) as $k | {key: "PROJ-\($k)", fields: {summary: "Issue \($k)", status: st("new"),
      issuetype: {name: "Story", hierarchyLevel: 0},
      parent: (if $k % 10 == 0 then null else par(($k % 400) + 101) end), labels: (if $k % 7 == 0 then ["team-a"] else [] end),
      created: "2026-10-01T00:00:00.000+0000", updated: "2026-10-25T00:00:00.000+0000"}}],
            pageInfo: {hasNextPage: false}}}' > "$T/big-children.json"
jq -nc '
  {issues: {nodes: [range(7001; 7201) as $k | {key: "PROJ-\($k)", fields: {updated: "2026-10-28T00:00:00.000+0000",
      parent: {key: "PROJ-\(($k % 400) + 101)", fields: {status: {name: "In Progress", statusCategory: {key: "indeterminate"}}}}}}],
            pageInfo: {hasNextPage: false}}}' > "$T/big-recent.json"
TYPES_F="$T/types.json"; jq -nc --argjson t "$(types_json)" '{issueTypes: $t}' > "$TYPES_F"

# timed LABEL COMMAND...: run with a limit of 10 seconds, and print the seconds that it took.
timed() {
  local label="$1" start end rc
  shift
  start=$(date +%s)
  timeout 10 "$@" > "$T/timed.out" 2> "$T/timed.err"
  rc=$?
  end=$(date +%s)
  echo "info: $label took $((end - start)) s"
  return $rc
}
export CLAUDE_PROJECT_DIR="$WORK"
timed "prepare" bash "$REVIEW" prepare --types "$TYPES_F" --containers "$T/big-containers.json" \
  --children "$T/big-children.json" --recent-closed "$T/big-recent.json"
assert_eq "0" "$?" "prepare finishes 5000 issues and 500 containers in 10 seconds"
cp "$T/timed.out" "$T/big-prepared.json"
timed "check" bash "$REVIEW" check --today "$TODAY" --expect containers=500 --expect children=5000 --expect recent_closed=200 "$T/big-prepared.json"
assert_eq "0" "$?" "check finishes in 10 seconds"
cp "$T/timed.out" "$T/big-report.json"
assert_jq "and the report holds the findings that the data implies" "$(cat "$T/big-report.json")" \
  '(.findings | length) > 100 and (.orphans | length) == 500 and (.containers | length) == 500 and (.children | length) == 5000'
timed "digest" bash "$REVIEW" digest "$T/big-report.json"
assert_eq "0" "$?" "digest finishes in 10 seconds"
echo "info: the digest is $(wc -c < "$T/timed.out" | tr -d ' ') bytes for this input"
printf '[{"kind":"close","title":"Close one","rationale":"r","evidence":["PROJ-101"],"actions":[{"action":"move","issue":"PROJ-1001","from":null,"to":"PROJ-101"}]}]' > "$T/big-props.json"
timed "plan" bash "$REVIEW" plan --report "$T/big-report.json" --proposals "$T/big-props.json"
assert_eq "0" "$?" "plan finishes in 10 seconds"
unset CLAUDE_PROJECT_DIR

align_finish
