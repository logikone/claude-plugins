#!/usr/bin/env bash
# Tests for jw-align.sh check: input handling, chains, verdicts, structural
# flags, the summary, and the noise warning. Every case builds its input with
# the helpers in align-lib.sh and runs in a throwaway project root.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

TODAY=2026-11-04
new_root
trap 'rm -rf "$WORK"' EXIT

# chk INPUT [ARGS...]: run check at the pinned date. Sets OUT, ERR, and RC.
chk() { local in="$1"; shift; align check --today "$TODAY" "$@" <<<"$in"; }

# ent KEY: the report entry of one issue.
ent() { printf '%s' "$OUT" | jq -c --arg k "$1" '.issues[] | select(.key == $k)'; }
# vd KEY: its verdict.
vd() { printf '%s' "$OUT" | jq -r --arg k "$1" '.issues[] | select(.key == $k) | .verdict'; }
# fk KEY FLAG: the keys of one flag on one issue, or the word none.
fk() {
  ent "$1" | jq -r --arg f "$2" \
    '[.flags[] | select(.flag == $f) | .keys] | if length == 0 then "none" else (.[0] | tojson) end'
}
# named: yes when ERR holds every argument, else ERR itself.
named() {
  local a
  for a in "$@"; do
    [[ "$ERR" == *"$a"* ]] || { printf '%s' "$ERR"; return; }
  done
  printf yes
}

# The standard chain: Program PROJ-2, Project PROJ-3, Epic PROJ-4, Story PROJ-10.
PG=$(issue PROJ-2 Program 3 indeterminate null)
PJ=$(issue PROJ-3 Project 2 indeterminate PROJ-2)
EP=$(issue PROJ-4 Epic 1 indeterminate PROJ-3)
ST=$(issue PROJ-10 Story 0 indeterminate PROJ-4)
SI=$(issue PROJ-1 'Strategic Initiative' 4 indeterminate null)
ANC=$(arr "$PG" "$PJ" "$EP")
STD_PILE=$(pile "$(arr "$ST")" "$ANC")

# --- Input and exits -------------------------------------------------------

chk "$(pile '[]' '[]')"
assert_eq "0" "$RC" "an empty pile exits 0"
assert_jq "an empty pile gives count_in 0, no issues, and no warnings" "$OUT" \
  '.summary.count_in == 0 and .issues == [] and .warnings == []'

# expect_rc2 DESC INPUT [ARGS...]: check exits 2.
expect_rc2() {
  local desc="$1" in="$2"; shift 2
  chk "$in" "$@"
  assert_eq "2" "$RC" "$desc exits 2"
}
expect_rc2 "input that is not JSON" 'not json'
expect_rc2 "empty input" ''
expect_rc2 "a missing issues" "$(pile '[]' '[]' | jq -c 'del(.issues)')"
expect_rc2 "a missing ancestors" "$(pile '[]' '[]' | jq -c 'del(.ancestors)')"
expect_rc2 "a missing types" "$(pile '[]' '[]' | jq -c 'del(.types)')"
expect_rc2 "an empty types" "$(pile '[]' '[]' '[]')"
expect_rc2 "an unknown flag" "$STD_PILE" --bogus
expect_rc2 "an unreadable FILE" "$STD_PILE" /nonexistent/pile.json
align check --today 2026-13-40 <<<"$STD_PILE"
assert_eq "2" "$RC" "--today 2026-13-40 exits 2"
expect_rc2 "a key 123" "$(pile "$(arr "$(issue 123 Story 0 new null)")" '[]')"
expect_rc2 "a key proj-1x" "$(pile "$(arr "$(issue proj-1x Story 0 new null)")" '[]')"
expect_rc2 "a duplicate key in issues" \
  "$(pile "$(arr "$(issue PROJ-11 Story 0 new null)" "$(issue PROJ-11 Story 0 new null)")" '[]')"

# A required key must be present. Its value may be null.
for k in status issuetype priority labels parent duedate issuelinks; do
  chk "$(printf '%s' "$STD_PILE" | jq -c --arg k "$k" 'del(.issues[0].fields[$k])')"
  assert_eq "2/yes" "$RC/$(named PROJ-10 "$k")" "a pile issue without $k exits 2 and names the key and the field"
done
for k in status issuetype priority parent duedate description updated; do
  chk "$(printf '%s' "$STD_PILE" | jq -c --arg k "$k" 'del(.ancestors[2].fields[$k])')"
  assert_eq "2/yes" "$RC/$(named PROJ-4 "$k")" "an ancestor without $k exits 2 and names the key and the field"
done
NX=$(issue PROJ-16 Story 0 new null "$(parent_ext OTHER-5 Project 2 indeterminate)")
for k in issuetype status priority; do
  chk "$(pile "$(arr "$NX")" '[]' | jq -c --arg k "$k" 'del(.issues[0].fields.parent.fields[$k])')"
  assert_eq "2/yes" "$RC/$(named PROJ-16 "$k")" "a nested external parent without $k exits 2 and names the key and the field"
done

chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new PROJ-4 '{"priority":null,"duedate":null,"labels":[],"issuelinks":[]}')")" \
  "$(arr "$(issue PROJ-4 Epic 1 new null '{"description":null,"updated":null,"priority":null}')")")"
assert_eq "0" "$RC" "null and empty values pass"

NOCAT=$(issue PROJ-4 Epic 1 indeterminate null '{"status":{"name":"Weird","statusCategory":{"key":"undefined","name":"No Category"}}}')
chk "$(pile "$(arr "$ST")" "$(arr "$NOCAT")")"
assert_jq "a status with an unknown category reads as null and counts as open" "$OUT" \
  '.issues[0].chain[0].status_category == null and .issues[0].verdict == "partial"'

chk "$(printf '%s' "$STD_PILE" | jq -c 'del(.issues[0].fields.summary) | del(.ancestors[2].fields.summary)')"
assert_eq "0" "$RC" "a missing summary passes"
assert_jq "a missing summary reads as null" "$OUT" '.issues[0].summary == null and .issues[0].chain[0].summary == null'

F=$(mktemp)
printf '%s' "$STD_PILE" > "$F"
align check --today "$TODAY" "$F" </dev/null; BY_FILE="$OUT"
align check --today "$TODAY" - <"$F"; BY_DASH="$OUT"
align check --today "$TODAY" <"$F"; BY_STDIN="$OUT"
rm -f "$F"
assert_eq "$BY_FILE" "$BY_DASH" "FILE and - give identical bytes"
assert_eq "$BY_FILE" "$BY_STDIN" "FILE and stdin give identical bytes"
assert_eq "0" "$([ -n "$BY_FILE" ] && echo 0 || echo 1)" "the FILE run printed a report"

chk "$STD_PILE"; PLAIN="$OUT"
chk "$(printf '%s' "$STD_PILE" | jq -c '.issues = {nodes: .issues}')"
assert_eq "$PLAIN" "$OUT" "issues as a nodes object match the plain array"
chk "$(printf '%s' "$STD_PILE" | jq -c '.issues = {issues: {nodes: .issues}}')"
assert_eq "$PLAIN" "$OUT" "issues as a search response match the plain array"
chk "$(printf '%s' "$STD_PILE" | jq -c '.ancestors = {nodes: .ancestors}')"
assert_eq "$PLAIN" "$OUT" "ancestors as a nodes object match the plain array"
chk "$(printf '%s' "$STD_PILE" | jq -c '.types = {issueTypes: .types}')"
assert_eq "$PLAIN" "$OUT" "types as a metadata response match the plain array"

NESTED_STORY=$(issue PROJ-14 Story 0 indeterminate null "$(parent_ext OTHER-5 Project 2 new High)")
chk "$(pile "$(arr "$NESTED_STORY")" '[]')"; WITH_FIELDS=$(ent PROJ-14 | jq -c .chain)
FLAT=$(printf '%s' "$NESTED_STORY" | jq -c '.fields.parent |= {key, issuetype: .fields.issuetype, status: .fields.status, priority: .fields.priority}')
chk "$(pile "$(arr "$FLAT")" '[]')"
assert_eq "$WITH_FIELDS" "$(ent PROJ-14 | jq -c .chain)" "a flat nested parent and a fields nested parent give the same external entry"

hier '"x"'
chk "$STD_PILE"
assert_eq "2" "$RC" "an invalid hierarchy config exits 2"
new_root

# --- Levels and anchor -----------------------------------------------------

# lvl_of TYPE_JSON [TYPES_JSON]: the chain level of an Epic-keyed ancestor
# whose issuetype is TYPE_JSON.
lvl_of() {
  local anc
  anc=$(issue PROJ-4 Epic 1 indeterminate null "{\"issuetype\": $1}")
  chk "$(pile "$(arr "$ST")" "$(arr "$anc")" "${2:-}")"
  ent PROJ-10 | jq -c '.chain[0].level'
}
assert_eq "2" "$(lvl_of '{"name":"Project","hierarchyLevel":"2"}')" "a numeric string hierarchyLevel gives its number"
assert_eq "5" "$(lvl_of '{"name":"Program","hierarchyLevel":5}')" "a present hierarchyLevel wins when types disagrees"
assert_eq "3" "$(lvl_of '{"name":"Program"}')" "a missing hierarchyLevel resolves through types by name"
SMALL_TYPES='[{"name":"Story","hierarchyLevel":0},{"name":"Program","hierarchyLevel":3}]'
assert_eq "1" "$(lvl_of '{"name":"Epic"}' "$SMALL_TYPES")" "a type named Epic that types does not list gives 1"

EXT_NOLVL=$(issue PROJ-16 Story 0 new null "$(parent_ext OTHER-5 Program 3 indeterminate)")
chk "$(pile "$(arr "$EXT_NOLVL" | jq -c 'del(.[0].fields.parent.fields.issuetype.hierarchyLevel)')" '[]')"
assert_eq "3" "$(ent PROJ-16 | jq -c '.chain[0].level')" "a nested external parent with no hierarchyLevel resolves through types"
EXT_UNKNOWN=$(issue PROJ-16 Story 0 new null "$(parent_ext OTHER-5 Mystery 3 indeterminate)")
chk "$(pile "$(arr "$EXT_UNKNOWN" | jq -c 'del(.[0].fields.parent.fields.issuetype.hierarchyLevel)')" '[]')"
assert_eq "2/yes" "$RC/$(named OTHER-5 Mystery)" "a nested external parent with an unknown type and no level exits 2"

anc=$(issue PROJ-4 Epic 1 indeterminate null '{"issuetype":{"name":"Mystery"}}')
chk "$(pile "$(arr "$ST")" "$(arr "$anc")")"
assert_eq "2/yes" "$RC/$(named PROJ-4 Mystery)" "an unknown type name with no level exits 2 and names the key and the type"
anc=$(issue PROJ-4 Epic 1 indeterminate null '{"issuetype":null}')
chk "$(pile "$(arr "$ST")" "$(arr "$anc")")"
assert_eq "2/yes" "$RC/$(named PROJ-4)" "a null issuetype exits 2 and names the key"

hier '{}'
chk "$STD_PILE"
assert_jq "the default anchor is the highest level in types" "$OUT" \
  '.meta.anchor_level == 4 and .meta.anchor_type == null'
hier '{"anchor_type":"Program"}'
chk "$STD_PILE"
assert_jq "anchor_type Program sets the anchor" "$OUT" \
  '.meta.anchor_level == 3 and .meta.anchor_type == "Program" and .meta.hierarchy.anchor_type == "Program"'
hier '{"anchor_type":"Galaxy"}'
chk "$STD_PILE"
assert_eq "2/yes" "$RC/$(named Galaxy)" "an anchor_type that names no type exits 2 and names it"
new_root
chk "$STD_PILE"
assert_jq "meta.applies is true with a type above Epic" "$OUT" '.meta.applies == true'
FLAT_TYPES='[{"name":"Story","hierarchyLevel":0},{"name":"Epic","hierarchyLevel":1},{"name":"Sub-task","hierarchyLevel":-1}]'
hier '{}'
chk "$(pile '[]' '[]' "$FLAT_TYPES")"
assert_jq "meta.applies is false when the types stop at Epic" "$OUT" '.meta.applies == false'
new_root
assert_eq "$TODAY" "$(printf '%s' "$PLAIN" | jq -r .meta.today)" "meta.today echoes --today"
align check <<<"$STD_PILE"
assert_jq "meta.today defaults to the system date" "$OUT" '.meta.today | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")'

# --- Chains and verdicts ---------------------------------------------------

chk "$STD_PILE"
assert_eq "aligned" "$(vd PROJ-10)" "a Story under Epic, Project, and Program is aligned"
assert_eq '["PROJ-4","PROJ-3","PROJ-2"]' "$(ent PROJ-10 | jq -c '[.chain[].key]')" "the chain runs nearest first"
assert_eq "3" "$(ent PROJ-10 | jq -c '.chain_top_level')" "chain_top_level is the Program level"
assert_jq "each chain entry carries its six fields" "$OUT" \
  '.issues[0].chain | all(.[]; keys == ["key","level","priority","status_category","summary","type"])'

hier '{}'
chk "$STD_PILE"
assert_eq "partial" "$(vd PROJ-10)" "the same pile with no anchor_type is partial"
new_root

OR=$(issue PROJ-11 Story 0 new null)
chk "$(pile "$(arr "$OR")" '[]')"
assert_eq "orphan" "$(vd PROJ-11)" "a Story with a null parent is an orphan"
assert_jq "an orphan has an empty chain and a null chain_top_level" "$OUT" \
  '.issues[0].chain == [] and .issues[0].chain_top_level == null'

SU=$(issue PROJ-12 Support 0 new null)
INC=$(issue PROJ-13 Incident 0 new PROJ-4)
BG=$(issue PROJ-17 Bug 0 new null)
INTAKE_PILE=$(pile "$(arr "$SU" "$INC" "$BG")" "$ANC")
chk "$INTAKE_PILE"
assert_eq "intake" "$(vd PROJ-12)" "a Support issue with no parent is intake"
assert_eq "intake" "$(vd PROJ-13)" "an Incident under an Epic is intake"
assert_eq "orphan" "$(vd PROJ-17)" "a Bug with no parent is an orphan"
hier '{"anchor_type":"Program","intake_types":["Bug"]}'
chk "$INTAKE_PILE"
assert_eq "intake" "$(vd PROJ-17)" "a Bug is intake when intake_types lists Bug"
new_root

chk "$(pile "$(arr "$PG")" '[]')"
assert_eq "anchor" "$(vd PROJ-2)" "a Program with no parent is the anchor"
assert_eq "null" "$(ent PROJ-2 | jq -c .chain_top_level)" "an anchor with no parent has a null chain_top_level"
PG2=$(issue PROJ-20 Program 3 indeterminate PROJ-1)
chk "$(pile "$(arr "$PG2")" "$(arr "$SI")")"
assert_eq "anchor" "$(vd PROJ-20)" "a Program under a Strategic Initiative is the anchor"
assert_eq '["PROJ-1"]/4' "$(ent PROJ-20 | jq -c '[.chain[].key]')/$(ent PROJ-20 | jq -c .chain_top_level)" \
  "the anchor's chain is still listed"

SUP3=$(issue PROJ-21 Support 3 new null)
chk "$(pile "$(arr "$SUP3")" '[]')"
assert_eq "intake" "$(vd PROJ-21)" "a Program-level Support issue is intake, which beats anchor"

STX1=$(issue PROJ-14 Story 0 indeterminate null "$(parent_ext OTHER-5 Project 2 indeterminate High)")
chk "$(pile "$(arr "$STX1")" '[]')"
assert_eq "external" "$(vd PROJ-14)" "a Story whose first parent is in another project is external"
assert_jq "the external entry comes from the nested parent" "$OUT" \
  '.issues[0].chain == [{"key":"OTHER-5","summary":null,"type":"Project","level":2,"status_category":"indeterminate","priority":"High","external":true}]'
assert_eq '["OTHER-5"]' "$(fk PROJ-14 chain_leaves_project)" "an external parent raises chain_leaves_project"

EPX=$(issue PROJ-5 Epic 1 indeterminate null "$(parent_ext OTHER-7 Project 2 indeterminate)")
STX=$(issue PROJ-15 Story 0 indeterminate PROJ-5)
MID=$(pile "$(arr "$STX")" "$(arr "$EPX")")
chk "$MID"
assert_eq "partial" "$(vd PROJ-15)" "a mid-chain leave is not external, and anchor Program makes it partial"
assert_jq "the mid-chain chain ends at the external parent" "$OUT" \
  '(.issues[0].chain | map(.key)) == ["PROJ-5","OTHER-7"] and .issues[0].chain[1].external == true and .issues[0].chain_top_level == 2'
assert_eq '["OTHER-7"]' "$(fk PROJ-15 chain_leaves_project)" "a mid-chain leave raises chain_leaves_project"
hier '{"anchor_type":"Project"}'
chk "$MID"
assert_eq "aligned" "$(vd PROJ-15)" "a mid-chain leave is aligned when the anchor is Project"
new_root

EPXD=$(issue PROJ-5 Epic 1 indeterminate null "$(parent_ext OTHER-7 Project 2 done)")
chk "$(pile "$(arr "$STX")" "$(arr "$EPXD")")"
assert_eq "stale" "$(vd PROJ-15)" "an external Done ancestor makes the issue stale"

EPD=$(issue PROJ-6 Epic 1 done PROJ-3)
STD=$(issue PROJ-18 Story 0 indeterminate PROJ-6)
STDONE=$(issue PROJ-19 Story 0 done PROJ-6)
chk "$(pile "$(arr "$STD" "$STDONE")" "$(arr "$PG" "$PJ" "$EPD")")"
assert_eq "stale" "$(vd PROJ-18)" "a Done Epic above an open Story makes it stale"
assert_eq "aligned" "$(vd PROJ-19)" "a Done Story under a Done Epic is not stale"

SUBPILE=$(pile "$(arr "$(issue PROJ-10 Story 0 new null)" "$(issue PROJ-30 Sub-task -1 new PROJ-10)")" '[]')
chk "$SUBPILE"
assert_eq "0/0" "$RC/$(ent PROJ-30 | jq -c '.chain[0].level')" "a level-0 parent found only in issues resolves"
assert_eq '["PROJ-10"]' "$(ent PROJ-30 | jq -c '[.chain[].key]')" "the Sub-task chain holds the Story"
assert_jq "a Sub-task under a Story has no skips_level flag and the report holds no card" "$OUT" \
  '(.issues[] | select(.key == "PROJ-30") | .flags | map(.flag) | index("skips_level")) == null and .cards == {}'

EPI=$(issue PROJ-4 Epic 1 indeterminate null)
ST10=$(issue PROJ-10 Story 0 new PROJ-4)
chk "$(pile "$(arr "$EPI" "$ST10")" '[]')"
assert_jq "a container found only in issues exits 3 with missing_ancestors" "$OUT" \
  '.error == "missing_ancestors" and .keys == ["PROJ-4"]'
assert_eq "3" "$RC" "a container found only in issues exits 3"
chk "$(pile "$(arr "$EPI" "$ST10")" "$(arr "$EPI")")"
assert_eq "0" "$RC" "the same container in ancestors exits 0"

chk "$(pile "$(arr "$(issue PROJ-31 Story 0 new PROJ-99)" "$(issue PROJ-32 Story 0 new PROJ-99)" "$(issue PROJ-33 Story 0 new PROJ-98)")" '[]')"
assert_eq "3" "$RC" "a missing parent exits 3"
assert_jq "the missing keys are sorted and unique, and stdout holds no issues" "$OUT" \
  '.error == "missing_ancestors" and .keys == ["PROJ-98","PROJ-99"] and (has("issues") | not)'
assert_eq "yes" "$(named PROJ-98 PROJ-99)" "stderr names the missing keys"

chk "$(pile "$(arr "$(issue PROJ-16 Story 0 new null "$(parent_ext OTHER-5 Project 2 new)")")" '[]')"
assert_eq "0" "$RC" "an external parent needs no ancestors entry"

CYC_A=$(issue PROJ-40 Epic 1 new PROJ-41)
CYC_B=$(issue PROJ-41 Epic 1 new PROJ-40)
chk "$(pile "$(arr "$(issue PROJ-42 Story 0 new PROJ-40)")" "$(arr "$CYC_A" "$CYC_B")")"
assert_eq "2/yes" "$RC/$(named PROJ-40)" "a two-Epic cycle exits 2 and names a key"
SELF=$(issue PROJ-43 Epic 1 new PROJ-43)
chk "$(pile "$(arr "$(issue PROJ-44 Story 0 new PROJ-43)")" "$(arr "$SELF")")"
assert_eq "2/yes" "$RC/$(named PROJ-43)" "an Epic that names itself exits 2 and names it"

SKIP=$(issue PROJ-45 Story 0 new PROJ-3)
chk "$(pile "$(arr "$SKIP" "$ST")" "$ANC")"
assert_eq '["PROJ-3"]' "$(fk PROJ-45 skips_level)" "a Story directly under a Project fires skips_level with that Project"
assert_eq "none" "$(fk PROJ-10 skips_level)" "an adjacent chain does not fire skips_level"

PJN=$(issue PROJ-3 Project 2 new PROJ-2)
EPN=$(issue PROJ-4 Epic 1 new PROJ-3)
NS_ANC=$(arr "$PG" "$PJN" "$EPN")
chk "$(pile "$(arr "$ST" "$(issue PROJ-46 Story 0 new PROJ-4)")" "$NS_ANC")"
assert_eq '["PROJ-4","PROJ-3"]' "$(fk PROJ-10 ancestor_not_started)" "ancestor_not_started lists the new ancestors for an in-progress issue"
assert_eq "none" "$(fk PROJ-46 ancestor_not_started)" "ancestor_not_started does not fire for a new issue"
STEN=$(issue PROJ-14 Story 0 indeterminate null "$(parent_ext OTHER-5 Project 2 new)")
chk "$(pile "$(arr "$STEN")" '[]')"
assert_eq '["OTHER-5"]' "$(fk PROJ-14 ancestor_not_started)" "ancestor_not_started fires for an external new ancestor"

EP12=$(issue PROJ-12 Epic 1 indeterminate null)
chk "$(pile "$(arr "$(issue PROJ-50 Story 0 new PROJ-12 '{"labels":["fit-ok-PROJ-12"]}')" \
  "$(issue PROJ-51 Story 0 new PROJ-12 '{"labels":["fit-ok-PROJ-13"]}')" \
  "$(issue PROJ-52 Story 0 new PROJ-12)")" "$(arr "$EP12")")"
assert_eq '["PROJ-12"]' "$(fk PROJ-50 fit_reviewed)" "fit_reviewed fires for the label that names the parent"
assert_eq "none" "$(fk PROJ-51 fit_reviewed)" "fit_reviewed does not fire for another key"
assert_eq "none" "$(fk PROJ-52 fit_reviewed)" "fit_reviewed does not fire with no label"

# --- Summary and warnings --------------------------------------------------

EPO=$(issue PROJ-7 Epic 1 indeterminate null)
MIXED=$(pile "$(arr "$ST" "$OR" "$SU" "$STX1" "$STD" "$PG2" "$(issue PROJ-25 Story 0 new PROJ-7)")" \
  "$(arr "$PG" "$PJ" "$EP" "$EPD" "$SI" "$EPO")")
chk "$MIXED"
assert_eq "0" "$RC" "the mixed pile exits 0"
assert_jq "the summary lists every verdict, with counts that match the entries" "$OUT" \
  '. as $r | (.summary.verdicts | keys) == ["aligned","anchor","external","intake","orphan","partial","stale"]
   and (.summary.verdicts | to_entries | all(.key as $k | .value == ([$r.issues[] | select(.verdict == $k)] | length)))'
assert_jq "the summary lists every flag, with counts that match the entries" "$OUT" \
  '. as $r | (.summary.flags | keys) == ["ancestor_card_incomplete","ancestor_has_out_of_scope_text","ancestor_not_started","ancestor_overdue","chain_leaves_project","fit_reviewed","skips_level"]
   and (.summary.flags | to_entries | all(.key as $k | .value == ([$r.issues[] | select(any(.flags[]; .flag == $k))] | length)))'
assert_jq "count_in equals the input count and every key appears once" "$OUT" \
  '.summary.count_in == 7 and ([.issues[].key] | sort) == ["PROJ-10","PROJ-11","PROJ-12","PROJ-14","PROJ-18","PROJ-20","PROJ-25"]'
assert_jq "the mixed pile holds one issue of each verdict" "$OUT" \
  '.summary.verdicts | to_entries | all(.value == 1)'

WARN='["Most chains stop below the anchor level. Check `hierarchy.anchor_type`."]'
hier '{}'
chk "$(pile "$(arr "$ST" "$(issue PROJ-51 Story 0 new PROJ-4)" "$(issue PROJ-52 Story 0 new PROJ-4)" "$OR" "$(issue PROJ-53 Story 0 new null)")" "$ANC")"
assert_eq "$WARN" "$(printf '%s' "$OUT" | jq -c .warnings)" "three partial issues of five print the noise warning"
chk "$(pile "$(arr "$ST" "$(issue PROJ-51 Story 0 new PROJ-4)" "$OR" "$(issue PROJ-53 Story 0 new null)")" "$ANC")"
assert_eq "[]" "$(printf '%s' "$OUT" | jq -c .warnings)" "two partial issues of four print no warning"
new_root

chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new null)" "$(issue PROJ-9 Story 0 new null)" "$(issue OTHER-3 Story 0 new null)" "$(issue PROJ-1 Story 0 new null)")" '[]')"
assert_eq '["OTHER-3","PROJ-1","PROJ-9","PROJ-10"]' "$(printf '%s' "$OUT" | jq -c '[.issues[].key]')" \
  "issues print in natural key order"

align_finish
