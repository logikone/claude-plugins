#!/usr/bin/env bash
# Tests for jw-review.sh prepare: the step that turns saved Jira responses into the
# input of check. As in jw-align.sh prepare, a wrapped search response gets a default
# for each key that Jira leaves out when the field is null or empty, and a bare array
# gets none, so a forgotten key still stops check. A key on two pages counts once.
# No page may vanish: a missing file, an empty file, or bad JSON exits 2.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

prep() { review prepare "$@"; }

TYPES_F=$(save types.json "$(jq -nc --argjson t "$(types_json)" '{issueTypes: $t}')")

PROJECT=$(issue PROJ-2 Project 2 indeterminate null '{"description":"## Purpose\nP","assignee":{"displayName":"A"}}')
EPIC=$(issue PROJ-4 Epic 1 indeterminate PROJ-2 '{"description":"## Purpose\nP"}')
STORY=$(issue PROJ-10 Story 0 indeterminate PROJ-4 '{"labels":["x"]}')
STORY2=$(issue PROJ-11 Story 0 new null)
CLOSED=$(issue PROJ-12 Story 0 done PROJ-4 '{"updated":"2026-10-01T00:00:00.000+0000"}')

CONT_F=$(save containers.json "$(wrap "$(arr "$(raw "$PROJECT")" "$(raw "$EPIC")")")")
CHILD_F=$(save children.json "$(wrap "$(arr "$(raw "$STORY")" "$(raw "$STORY2")")")")
REC_F=$(save recent.json "$(wrap "$(arr "$(raw "$CLOSED")")")")

# --- The shape of the output -----------------------------------------------------

prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" --recent-closed "$REC_F"
assert_eq "0" "$RC" "prepare over raw responses exits 0"
BASE="$OUT"
assert_jq "the output holds the five keys" "$BASE" 'keys == ["children","containers","probe","recent_closed","types"]'
assert_jq "containers hold both issues" "$BASE" '[.containers[].key] == ["PROJ-2","PROJ-4"]'
assert_jq "children hold both issues" "$BASE" '[.children[].key] == ["PROJ-10","PROJ-11"]'
assert_jq "recent_closed holds the closed issue" "$BASE" '[.recent_closed[].key] == ["PROJ-12"]'
assert_jq "probe is an empty list when no --probe is given" "$BASE" '.probe == []'
assert_jq "types pass through as given" "$BASE" '.types.issueTypes | length == 10 and .[0].name == "Strategic Initiative"'
assert_jq "a field that is present keeps its value" "$BASE" \
  '(.children[] | select(.key == "PROJ-10") | .fields.labels == ["x"] and .fields.parent.key == "PROJ-4")
   and (.recent_closed[0].fields.updated == "2026-10-01T00:00:00.000+0000")'
assert_eq "$(printf '%s' "$BASE" | jq -S -c .)" "$BASE" "prepare prints one sorted compact line"
prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" --recent-closed "$REC_F"
assert_eq "$BASE" "$OUT" "the same files give the same bytes"

prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F"
assert_jq "recent_closed is an empty list when no --recent-closed is given" "$OUT" '.recent_closed == []'

# --- Fills on a wrapped response --------------------------------------------------
# A search names its fields, and Jira leaves out a null or empty one. The default
# depends on the query, because a key that the query never asked for stays absent.

BARE_C=$(issue PROJ-2 Project 2 new null | jq -c 'del(.fields.parent, .fields.labels, .fields.priority, .fields.assignee, .fields.description)')
BARE_C_F=$(save sparse-c.json "$(wrap "$(arr "$BARE_C")")")
prep --types "$TYPES_F" --containers "$BARE_C_F" --children "$CHILD_F"
assert_jq "a container gains a null parent" "$OUT" '.containers[0].fields | has("parent") and .parent == null'
assert_jq "a container gains an empty labels list" "$OUT" '.containers[0].fields.labels == []'
assert_jq "a container gains a null priority" "$OUT" '.containers[0].fields | has("priority") and .priority == null'
assert_jq "a container gains a null assignee" "$OUT" '.containers[0].fields | has("assignee") and .assignee == null'
assert_jq "a container gains a null description" "$OUT" '.containers[0].fields | has("description") and .description == null'

BARE_K=$(issue PROJ-11 Story 0 new null | jq -c 'del(.fields.parent, .fields.labels, .fields.priority, .fields.description)')
BARE_K_F=$(save sparse-k.json "$(wrap "$(arr "$BARE_K")")")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$BARE_K_F"
assert_jq "a child gains a null parent and an empty labels list" "$OUT" \
  '.children[0].fields | has("parent") and .parent == null and .labels == []'
assert_jq "a child gains no priority, assignee, or description" "$OUT" \
  '.children[0].fields | (has("priority") or has("assignee") or has("description")) | not'

BARE_R=$(issue PROJ-12 Story 0 done PROJ-4 | jq -c 'del(.fields.parent, .fields.labels)')
BARE_R_F=$(save sparse-r.json "$(wrap "$(arr "$BARE_R")")")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" --recent-closed "$BARE_R_F" --probe "$BARE_R_F"
assert_jq "a recent_closed issue gains a null parent only" "$OUT" \
  '.recent_closed[0].fields | has("parent") and .parent == null and (has("labels") | not)'
assert_jq "a probe issue gains a null parent only" "$OUT" \
  '.probe[0].fields | has("parent") and .parent == null and (has("labels") | not)'

NODES_F=$(save nodes.json "$(jq -nc --argjson n "$(arr "$(raw "$STORY2")")" '{nodes: $n}')")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$NODES_F"
assert_jq "a nodes object is filled like a search response" "$OUT" '.children[0].fields | has("parent") and .parent == null'

# --- A bare array stays strict ------------------------------------------------------
# The caller's own projection gets no default. check, in a later step, stops on the gap.

STRICT_F=$(save strict.json "$(arr "$(raw "$STORY2" | jq -c 'del(.fields.labels)')")")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$STRICT_F"
assert_eq "0" "$RC" "prepare passes a bare array through"
assert_jq "a bare array is not filled" "$OUT" '.children[0].fields | (has("parent") or has("labels")) | not'

# --- Pages and duplicates ---------------------------------------------------------------

P1=$(save p1.json "$(wrap "$(arr "$(raw "$STORY")" "$(raw "$STORY2")")")")
CHANGED=$(issue PROJ-11 Story 0 new null '{"summary":"Changed while the pages loaded"}')
OTHER=$(issue PROJ-13 Story 0 new null)
P2=$(save p2.json "$(wrap "$(arr "$(raw "$CHANGED")" "$(raw "$OTHER")")")")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$P1" --children "$P2"
assert_jq "two pages join into one list, in page order" "$OUT" '[.children[].key] == ["PROJ-10","PROJ-11","PROJ-13"]'
assert_jq "a key on two pages counts once and the first page wins" "$OUT" \
  '[.children[] | select(.key == "PROJ-11")] | length == 1 and .[0].fields.summary == "Summary of PROJ-11"'

C2=$(save c2.json "$(wrap "$(arr "$(raw "$EPIC")")")")
prep --types "$TYPES_F" --containers "$CONT_F" --containers "$C2" --children "$CHILD_F"
assert_jq "a container on two pages counts once" "$OUT" '[.containers[].key] == ["PROJ-2","PROJ-4"]'

PR1=$(save pr1.json "$(wrap "$(arr "$(raw "$CLOSED")")")")
PR2=$(save pr2.json "$(wrap "$(arr "$(raw "$CLOSED")" "$(raw "$(issue PROJ-14 Story 0 done PROJ-4)")")")")
prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" --probe "$PR1" --probe "$PR2"
assert_jq "probe pages join and count a key once" "$OUT" '[.probe[].key] == ["PROJ-12","PROJ-14"]'

# --- Scale ---------------------------------------------------------------------------------
# 60 pages of 50 issues give 3000 keys. No page and no key is dropped.

SCALE_ARGS=()
for p in $(seq 0 59); do
  f="$T/scale-$p.json"
  jq -nc --argjson p "$p" '
    {issues: {nodes: [range(0; 50) as $i | ($p * 50 + $i + 1000) as $n
      | {key: "PROJ-\($n)", fields: {summary: "S\($n)", status: {name: "To Do", statusCategory: {key: "new"}},
         issuetype: {name: "Story", hierarchyLevel: 0}, created: "2026-01-01T00:00:00.000+0000", updated: "2026-01-02T00:00:00.000+0000"}}],
       pageInfo: {hasNextPage: true}}}' > "$f"
  SCALE_ARGS+=(--children "$f")
done
prep --types "$TYPES_F" --containers "$CONT_F" "${SCALE_ARGS[@]}"
assert_eq "0/3000/3000" "$RC/$(printf '%s' "$OUT" | jq -c '.children | length')/$(printf '%s' "$OUT" | jq -c '[.children[].key] | unique | length')" \
  "60 pages of 50 issues give 3000 distinct children"

# --- Bad calls ----------------------------------------------------------------------------------

prep --containers "$CONT_F" --children "$CHILD_F"
assert_eq "2" "$RC" "prepare with no --types exits 2"
assert_eq "jw-review.sh: prepare needs --types FILE" "$ERR" "the no-types message names the flag"
prep --types "$TYPES_F" --children "$CHILD_F"
assert_eq "2" "$RC" "prepare with no --containers exits 2"
assert_eq "jw-review.sh: prepare needs --containers FILE" "$ERR" "the no-containers message names the flag"
prep --types "$TYPES_F" --containers "$CONT_F"
assert_eq "2" "$RC" "prepare with no --children exits 2"
assert_eq "jw-review.sh: prepare needs --children FILE" "$ERR" "the no-children message names the flag"

prep --types "$TYPES_F" --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F"
assert_eq "2" "$RC" "two types files exit 2"
assert_eq "jw-review.sh: --types is given twice" "$ERR" "the twice message names the flag"
prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" --bogus
assert_eq "2" "$RC" "an unknown flag exits 2"
assert_eq "jw-review.sh: unknown flag --bogus" "$ERR" "the unknown-flag message names the flag"
prep --types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F" "$CHILD_F"
assert_eq "2" "$RC" "a bare file name exits 2"
prep --types "$TYPES_F" --containers "$CONT_F" --children
assert_eq "2" "$RC" "a flag with no value exits 2"
assert_eq "jw-review.sh: --children needs a file" "$ERR" "the no-value message names the flag"

for kind in containers children recent-closed probe; do
  args=(--types "$TYPES_F" --containers "$CONT_F" --children "$CHILD_F")
  prep "${args[@]}" "--$kind" "$T/absent.json"
  assert_eq "2/jw-review.sh: cannot read $T/absent.json" "$RC/$ERR" "a --$kind file that does not exist exits 2 and names the file"
done

BAD_F=$(save bad.json '{"issues": ')
prep --types "$TYPES_F" --containers "$CONT_F" --children "$BAD_F"
assert_eq "2/jw-review.sh: $T/bad.json is not valid JSON" "$RC/$ERR" "a file that is not JSON exits 2 and names the file"
: > "$T/empty.json"
prep --types "$TYPES_F" --containers "$CONT_F" --children "$T/empty.json"
assert_eq "2/jw-review.sh: $T/empty.json is empty" "$RC/$ERR" "an empty file exits 2 and names the file"
NOLIST_F=$(save nolist.json '{"unrelated": 1}')
prep --types "$TYPES_F" --containers "$CONT_F" --children "$NOLIST_F"
assert_eq "2/jw-review.sh: a children file must be an array, a nodes object, or a search response" "$RC/$ERR" \
  "a file that holds no issue list exits 2 and names the kind of file"
prep --types "$NOLIST_F" --containers "$CONT_F" --children "$CHILD_F"
assert_eq "0" "$RC" "the types value passes through without a shape check, as in jw-align.sh prepare"

review
assert_eq "2" "$RC" "no command exits 2"
case "$ERR" in
  *"jw-review.sh prepare"*) HAS=yes ;;
  *) HAS=no ;;
esac
assert_eq "yes" "$HAS" "the usage lists prepare"

align_finish
