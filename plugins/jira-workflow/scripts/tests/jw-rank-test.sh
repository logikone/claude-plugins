#!/usr/bin/env bash
# Rank saved Jira data in a project with its own settings.
set -eu -o pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/align-lib.sh"
new_root
trap 'rm -rf "$WORK"' EXIT
TREE="$DIR/fixtures/rank/tree.json"
DEPS="$DIR/fixtures/rank/dependencies.json"
rank() { CLAUDE_PROJECT_DIR="$WORK" bash "$DIR/../jw-rank.sh" check --today 2026-11-19 "$@"; }
check() { assert_jq "$1" "$OUT" "$2"; }
bad() {
  local rc=0
  rank "$@" > "$WORK/out" 2>"$WORK/err" || rc=$?
  assert_eq 2 "$rc" "invalid input exits 2 ($*)"
  assert_eq '' "$(cat "$WORK/out")" "invalid input gives no partial report"
}

OUT=$(rank "$TREE")
check "a leaf inherits through two containers" '
  .groups.start_now[] | select(.key == "LEAF-1") |
  .epic == "EPIC-2" and .effective_priority == "High" and .priority_source == "inherited:INIT-1"'
check "an empty chain defaults to Medium" '
  .groups.start_now[] | select(.key == "LEAF-2") |
  .effective_priority == "Medium" and .priority_source == "default"'
check "the rollup includes nested leaves and empty Epics" '
  [.epics[] | [.key,.rank,.effective_priority,.ready]] ==
  [["INIT-1",1,"High",2],["EPIC-2",2,"High",2],["EPIC-3",3,"Medium",1],["EPIC-4",4,"Medium",0]]'
check "unlisted priorities stay visible below listed priorities" '
  [.groups.start_now[] | [.key,.effective_priority]] ==
  [["LEAF-1","High"],["LEAF-2","Medium"],["LEAF-3","Unlisted"]]'
assert_eq "$OUT" "$(rank < "$TREE")" "file and stdin give the same bytes"

hier '{"priority_unset":[],"priority_order":["Medium","Unlisted","High"],"hard_signals":{"due_soon_days":0}}'
OUT=$(rank "$TREE")
check "an empty unset list keeps the leaf priority" '
  .groups.start_now[] | select(.key == "LEAF-1") |
  .priority_source == "own" and .effective_priority == "Medium"'
check "the shared priority order controls the ranking" '
  [.groups.start_now[].key] == ["LEAF-2","LEAF-1","LEAF-3"]'
OUT=$(rank "$DEPS")
check "the configured due window controls the flag" '
  .groups.start_now[] | select(.key == "LEAF-4") | .flags == []'
hier '{}'

OUT=$(rank "$DEPS")
check "Done blockers release work and unrelated links have no effect" '
  [.groups.start_now[].key] == ["LEAF-4","LEAF-1","LEAF-11"]'
check "the second wave names every first-wave blocker once" '
  [.groups.next_wave[] | [.key,.after]] == [["LEAF-2",["LEAF-1","LEAF-4"]]]'
check "external blockers and deeper dependencies keep leaves out of the next wave" '
  [.groups.not_ready[] | select(.reason | startswith("blocked")) | .key] == ["LEAF-3","LEAF-5","LEAF-10"] and
  any(.groups.not_ready[]; .key == "LEAF-5" and (.reason | contains("EXT-1")))'
check "only cycle members get the cycle reason" '
  [.groups.not_ready[] | select(.reason == "cycle") | .key] == ["LEAF-8","LEAF-9","LEAF-12"]'
check "In Progress leaves appear only in flight and Done leaves disappear" '
  [.groups.in_flight[] | [.key,.assignee]] == [["LEAF-6","Test Owner"]] and
  ([.groups[][] | .key] | length == 11 and length == (unique | length) and index("LEAF-7") == null)'
check "the due window includes its last day" '
  [.groups.start_now[] | [.key,.flags]] ==
  [["LEAF-4",["due soon"]],["LEAF-1",[]],["LEAF-11",["overdue"]]]'
check "Epic counts include distinct leaves in other Epics" '
  .epics[0] | .key == "EPIC-2" and .ready == 3 and .blocked == 5 and
  .unblocks == ["EPIC-3"] and .unblocks_count == 1'
OUT=$(jq '(.issues | INDEX(.key)) as $by_key |
  .issues = [$by_key["EPIC-3"], $by_key["EPIC-2"], $by_key["LEAF-7"], $by_key["LEAF-1"],
             $by_key["LEAF-2"], ($by_key["LEAF-11"] | .fields.parent.key = "EPIC-3")]' "$DEPS" | rank)
check "cross-Epic dependencies break a tie in priority and ready count" '
  [.epics[] | [.key,.ready,.unblocks_count]] == [["EPIC-2",1,1],["EPIC-3",1,0]]'
printf '%s' '{"LEAF-4":"fail:acceptance_criteria","LEAF-11":"pass"}' > "$WORK/dor"
OUT=$(rank --dor "$WORK/dor" "$DEPS")
check "the report distinguishes passed and unchecked DoR" '
  any(.groups.start_now[]; .key == "LEAF-11" and .dor == "pass") and
  any(.groups.start_now[]; .key == "LEAF-1" and .dor == "unchecked")'
check "a failed DoR names the gap and changes the next wave" '
  any(.groups.not_ready[]; .key == "LEAF-4" and (.reason | contains("acceptance_criteria"))) and
  .groups.next_wave == [] and [.groups.start_now[].key] == ["LEAF-1","LEAF-11"]'

# Give four Epics six ready leaves each. Each key occurs in one output group.
OUT=$(jq '.issues[1] as $epic | .issues[4] as $leaf |
  .issues = [range(1;5) as $e | ($epic | .key = "EPIC-\($e)" | .fields.parent.key = "PROG-1"),
    (range(1;7) as $i | $leaf | .key = "LEAF-\($e)\($i)" | .fields.parent.key = "EPIC-\($e)")]' "$TREE" | rank)
check "both caps limit Start now and keep overflow visible" '
  .meta.caps == {epics:3, leaves_per_epic:5} and .meta.counts.open_leaves == 24 and
  ([.groups.start_now[] | .epic] | group_by(.) | map([.[0],length])) ==
  [["EPIC-1",5],["EPIC-2",5],["EPIC-3",5]] and
  ([.groups.next_wave[].key] == ["LEAF-16","LEAF-26","LEAF-36","LEAF-41","LEAF-42","LEAF-43","LEAF-44","LEAF-45","LEAF-46"]) and
  all(.groups.next_wave[]; .reason == "cap" and .after == [])'
OUT=$(jq '.root = "EPIC-2" | .ancestors = [.issues[0],.issues[1]] | .issues = [.issues[4]]' "$TREE" | rank)
check "a root Epic can supply priority and hold Start-now leaves" '
  .epics == [] and .groups.start_now[0].epic == "EPIC-2" and .groups.start_now[0].priority_source == "inherited:INIT-1"'
OUT=$(jq '.root = "EPIC-2" | .ancestors = [.issues[0]] | .issues = [.issues[4]]' "$TREE" | rank)
check "a key-only root connects its leaves to the supplied ancestors" '
  .groups.start_now[0].priority_source == "inherited:INIT-1"'
OUT=$(jq '.root = "EPIC-2" | .ancestors = [.issues[0]] | .issues = [.issues[4]] |
  .issues[0].fields.parent.fields.priority = {name:"Low"}' "$TREE" | rank)
check "the root priority in a parent projection takes precedence over a higher ancestor" '
  .groups.start_now[0].priority_source == "inherited:EPIC-2" and .groups.start_now[0].effective_priority == "Low"'
OUT=$(jq '.issues |= {issues:.,total:length}' "$TREE" | rank)
check "a complete search response keeps every issue" '.meta.counts == {epics:4,open_leaves:3}'
OUT=$(jq '.issues = []' "$TREE" | rank)
check "an empty container gives four empty groups" '
  .epics == [] and .groups == {start_now:[],next_wave:[],not_ready:[],in_flight:[]} and .meta.counts.open_leaves == 0'

bad <<< '{'
bad <<< ''
bad <<< '{} {}'
for edit in 'del(.root)' '.types = []' '.types[0].name = null' '.issues[0].fields = []' '.issues[0].fields.issuelinks = false' '.issues += [.issues[0]]' \
    '.issues[1].fields.parent.key = "MISSING-1"' '.issues[0].fields.parent.key = "EPIC-2"' \
    '.issues |= {nodes:., total:(length+1)}'; do
  jq "$edit" "$TREE" > "$WORK/bad"
  bad "$WORK/bad"
done
printf '%s' '{"LEAF-1":"fail:"}' > "$WORK/dor"
bad --dor "$WORK/dor" "$TREE"
bad --dor "$WORK/missing" "$TREE"
bad --today 2026-02-30 "$TREE"
align_finish
