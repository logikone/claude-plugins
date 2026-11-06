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
for bad in 2026-02-30 2026-02-29 2026-04-31 2100-02-29; do
  align check --today "$bad" <<<"$STD_PILE"
  assert_eq "2/yes" "$RC/$(named "$bad")" "--today $bad is not a calendar date, so it exits 2 and names it"
done
for good in 2024-02-29 2000-02-29 2026-04-30 2026-12-31; do
  align check --today "$good" <<<"$STD_PILE"
  assert_eq "0" "$RC" "--today $good is a calendar date"
done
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

# A duplicate key in ancestors exits 2, in either order. Without the check the
# last entry wins, and the verdict then depends on the order of the input.
EP_OPEN=$(issue PROJ-4 Epic 1 indeterminate PROJ-3 '{"description":"## Purpose\nP"}')
EP_DONE=$(issue PROJ-4 Epic 1 done PROJ-3)
chk "$(pile "$(arr "$ST")" "$(arr "$PG" "$PJ" "$EP_OPEN" "$EP_DONE")")"
assert_eq "2/yes" "$RC/$(named PROJ-4 ancestors)" "a duplicate key in ancestors exits 2 and names the key"
chk "$(pile "$(arr "$ST")" "$(arr "$PG" "$PJ" "$EP_DONE" "$EP_OPEN")")"
assert_eq "2/yes" "$RC/$(named PROJ-4 ancestors)" "a duplicate key in ancestors exits 2 with the entries reversed"
chk "$(pile "$(arr "$ST")" "$(arr "$PG" "$PJ" "$EP" "$EP")")"
assert_eq "2" "$RC" "an identical duplicate key in ancestors exits 2 too"

# A required key of the wrong type exits 2. The skill re-types the projection,
# and a flattened value, such as a bare status name, would otherwise change a
# verdict or drop a hard signal with exit 0.
for spec in 'labels|"fit-ok-PROJ-4"' 'issuelinks|{"type":{"outward":"blocks"}}' 'status|"Done"' 'duedate|5' 'issuetype|"Story"'; do
  k=${spec%%|*}
  v=${spec#*|}
  chk "$(printf '%s' "$STD_PILE" | jq -c --arg k "$k" --argjson v "$v" '.issues[0].fields[$k] = $v')"
  assert_eq "2/yes" "$RC/$(named PROJ-10 "$k")" "a pile issue with a wrong-typed $k exits 2 and names the key and the field"
done
for spec in 'status|"Done"' 'duedate|5' 'priority|7'; do
  k=${spec%%|*}
  v=${spec#*|}
  chk "$(printf '%s' "$STD_PILE" | jq -c --arg k "$k" --argjson v "$v" '.ancestors[2].fields[$k] = $v')"
  assert_eq "2/yes" "$RC/$(named PROJ-4 "$k")" "an ancestor with a wrong-typed $k exits 2 and names the key and the field"
done
chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new PROJ-4 '{"priority":"High"}')")" "$ANC")"
assert_eq "0" "$RC" "a bare priority name is accepted"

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

# A level that Jira writes as 1.0 prints as 1 on every jq. A newer jq keeps the
# literal, so the program must not pass it through.
FLOAT_PILE=$(printf '%s' "$STD_PILE" | sed 's/"hierarchyLevel":1}/"hierarchyLevel":1.0}/; s/"hierarchyLevel":3}/"hierarchyLevel":3.0}/g')
chk "$FLOAT_PILE"
assert_eq "1/3" "$(printf '%s' "$OUT" | jq -c '.issues[0].chain[0].level')/$(printf '%s' "$OUT" | jq -c '.issues[0].chain_top_level')" \
  "a level written as 1.0 prints as 1"
FLOAT_TYPES=$(types_json | sed 's/"hierarchyLevel":3,/"hierarchyLevel":3.0,/')
chk "$(pile "$(arr "$ST")" "$ANC" "$FLOAT_TYPES")"
assert_eq "3" "$(printf '%s' "$OUT" | jq -c '.meta.anchor_level')" "a type level written as 3.0 gives an anchor level of 3"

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

# The same key in issues and ancestors must agree on status category, type,
# priority, and parent. Two views of one issue would print two answers.
EP_IN_PILE=$(issue PROJ-4 Epic 1 indeterminate PROJ-3 '{"priority":{"name":"High"}}')
EP_AS_ANC=$(issue PROJ-4 Epic 1 new PROJ-3 '{"priority":{"name":"Low"}}')
chk "$(pile "$(arr "$EP_IN_PILE" "$ST")" "$(arr "$PG" "$PJ" "$EP_AS_ANC")")"
assert_eq "3" "$RC" "the same key with different data in issues and ancestors exits 3"
assert_jq "the conflict is conflicting_issues and names the key" "$OUT" '.error == "conflicting_issues" and .keys == ["PROJ-4"]'
assert_eq "yes" "$(named PROJ-4 conflicting_issues)" "stderr names the conflict and the key"
EP_SAME_CAT=$(issue PROJ-4 Epic 1 indeterminate PROJ-3 '{"priority":{"name":"High"},"description":"## Purpose\nP","status":{"name":"In Review","statusCategory":{"key":"indeterminate"}}}')
chk "$(pile "$(arr "$EP_IN_PILE" "$ST")" "$(arr "$PG" "$PJ" "$EP_SAME_CAT")")"
assert_eq "0" "$RC" "the same key with the same data, a different status name, and a description passes"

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

WARN='["Most chains stop below the anchor level. The chains of those issues end at Program (3 issues). Set `hierarchy.anchor_type` to that type."]'
hier '{}'
chk "$(pile "$(arr "$ST" "$(issue PROJ-51 Story 0 new PROJ-4)" "$(issue PROJ-52 Story 0 new PROJ-4)" "$OR" "$(issue PROJ-53 Story 0 new null)")" "$ANC")"
assert_eq "$WARN" "$(printf '%s' "$OUT" | jq -c .warnings)" "three partial issues of five print the noise warning"
chk "$(pile "$(arr "$ST" "$(issue PROJ-51 Story 0 new PROJ-4)" "$OR" "$(issue PROJ-53 Story 0 new null)")" "$ANC")"
assert_eq "[]" "$(printf '%s' "$OUT" | jq -c .warnings)" "two partial issues of four print no warning"

# The warning names the types where the partial chains end, most chains first, so
# the first run shows which type to set. A tie goes to the higher level. Every
# container above a story needs its own ancestors entry.
PJT=$(issue PROJ-8 Project 2 indeterminate null)
ANC_TOPS=$(arr "$EPO" "$PJT" "$PG")
under() { issue "$1" Story 0 new "$2"; }
warn_for() { chk "$(pile "$1" "$ANC_TOPS")"; printf '%s' "$OUT" | jq -r '.warnings[0] // "none"'; }

assert_eq 'Most chains stop below the anchor level. The chains of those issues end at Epic (3 issues) and Project (1 issue). Set `hierarchy.anchor_type` to one of these types.' \
  "$(warn_for "$(arr "$(under PROJ-61 PROJ-7)" "$(under PROJ-62 PROJ-7)" "$(under PROJ-63 PROJ-7)" "$(under PROJ-64 PROJ-8)" "$(under PROJ-65 null)")")" \
  "the warning lists two types, most chains first, with a singular count"
assert_eq 'Most chains stop below the anchor level. The chains of those issues end at Project (2 issues) and Epic (2 issues). Set `hierarchy.anchor_type` to one of these types.' \
  "$(warn_for "$(arr "$(under PROJ-61 PROJ-7)" "$(under PROJ-62 PROJ-7)" "$(under PROJ-64 PROJ-8)" "$(under PROJ-66 PROJ-8)" "$(under PROJ-65 null)")")" \
  "a tie in the count goes to the higher level"
assert_eq 'Most chains stop below the anchor level. The chains of those issues end at Project (2 issues), Epic (2 issues), and Program (1 issue). Set `hierarchy.anchor_type` to one of these types.' \
  "$(warn_for "$(arr "$(under PROJ-61 PROJ-7)" "$(under PROJ-62 PROJ-7)" "$(under PROJ-64 PROJ-8)" "$(under PROJ-66 PROJ-8)" "$(under PROJ-67 PROJ-2)" "$(under PROJ-65 null)")")" \
  "the warning lists three types with a comma before the last"
# An aligned issue sits in the pile, and its chain top is the anchor type. Only the
# partial chains count, or the warning would offer the anchor it came from.
EP9=$(issue PROJ-9 Epic 1 indeterminate PROJ-1)
chk "$(pile "$(arr "$(under PROJ-61 PROJ-7)" "$(under PROJ-62 PROJ-7)" "$(under PROJ-63 PROJ-7)" "$(under PROJ-69 PROJ-9)")" "$(arr "$EPO" "$EP9" "$SI")")"
assert_eq "aligned" "$(printf '%s' "$OUT" | jq -r '.issues[] | select(.key == "PROJ-69") | .verdict')" \
  "the fixture holds one aligned issue"
assert_eq 'Most chains stop below the anchor level. The chains of those issues end at Epic (3 issues). Set `hierarchy.anchor_type` to that type.' \
  "$(printf '%s' "$OUT" | jq -r '.warnings[0] // "none"')" \
  "an aligned issue adds no type to the warning"
assert_eq "none" "$(warn_for "$(arr "$(under PROJ-61 PROJ-7)" "$(under PROJ-65 null)" "$(under PROJ-68 null)")")" \
  "one partial issue of three prints no warning, whatever type it ends at"
new_root

chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new null)" "$(issue PROJ-9 Story 0 new null)" "$(issue OTHER-3 Story 0 new null)" "$(issue PROJ-1 Story 0 new null)")" '[]')"
assert_eq '["OTHER-3","PROJ-1","PROJ-9","PROJ-10"]' "$(printf '%s' "$OUT" | jq -c '[.issues[].key]')" \
  "issues print in natural key order"

# --- Cards and sections ----------------------------------------------------

# desc_anc KEY TYPE LEVEL PARENT DESCRIPTION [FIELDS_JSON]: an open ancestor
# whose description is DESCRIPTION. FIELDS_JSON merges into its fields.
desc_anc() {
  local extra="${6:-}"
  [ -n "$extra" ] || extra='{}'
  issue "$1" "$2" "$3" indeterminate "$4" \
    "$(jq -nc --arg d "$5" --argjson x "$extra" '{description: $d} + $x')"
}
# card_of ANCESTOR_JSON: check a Story under the ancestor and print its card.
card_of() {
  local key
  key=$(printf '%s' "$1" | jq -r .key)
  chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new "$key")")" "$(arr "$1")")"
  printf '%s' "$OUT" | jq -c --arg k "$key" '.cards[$k]'
}
# sec ANCESTOR_JSON KEY: one section of its card, as JSON, or "<none>".
sec() { card_of "$1" | jq -c --arg s "$2" '.sections[$s] // "<none>"'; }
# miss ANCESTOR_JSON: the missing list of its card.
miss() { card_of "$1" | jq -c .missing; }
# epic DESCRIPTION: an Epic ancestor with this description.
epic() { desc_anc PROJ-4 Epic 1 null "$1"; }

for lab in '## Purpose' '### purpose' '**Purpose**' '**Purpose:**' 'Purpose' 'Purpose:' 'h2. Purpose'; do
  assert_eq '"Why it exists."' "$(sec "$(epic "$(printf '%s\nWhy it exists.' "$lab")")" purpose)" \
    "the label form '$lab' yields a purpose section"
done
assert_eq '["purpose"]' "$(miss "$(epic 'Purpose: text on the same line')")" \
  "a label with text on its own line does not count"
assert_eq '"P1"/"K1"' \
  "$(sec "$(epic $'## Purpose\nP1\n## KPIs\nK1')" purpose)/$(sec "$(epic $'## Purpose\nP1\n## KPIs\nK1')" kpis)" \
  "a section ends at the next heading"
assert_eq '"P1"/"K1"' \
  "$(sec "$(epic $'Purpose\nP1\nKPIs\nK1')" purpose)/$(sec "$(epic $'Purpose\nP1\nKPIs\nK1')" kpis)" \
  "a section ends at the next alias line"
OWNER=$(epic $'## Purpose\nP1\n## Owner\nsomeone else\n## KPIs\nK1')
assert_eq '"P1"/"K1"' "$(sec "$OWNER" purpose)/$(sec "$OWNER" kpis)" \
  "an unknown heading ends a section, and its text joins nothing"
assert_jq "an unknown heading adds no section" "$(card_of "$OWNER")" '.sections | keys == ["kpis","purpose"]'
assert_eq '"Line one\n\n- item\n  - nested\n\nLine two"' \
  "$(sec "$(epic $'## Purpose\n\n\nLine one\n\n- item\n  - nested\n\nLine two\n\n\n## KPIs\nK')" purpose)" \
  "section text is verbatim, and the outer blank lines go"
assert_eq '"A\nB"' "$(sec "$(epic $'## Purpose\nA\n## KPIs\nK\n## Why\nB')" purpose)" \
  "two sections with one key join in document order"
TEMPLATE_EPIC=$'## Objective\nO\n\n## Success Metrics\n- m\n\n## Scope\nIn scope:\n- a\n\nOut of scope:\n- b\n\n## Child Issues\nlinks'
assert_eq '"- a"/"- b"/[]' \
  "$(sec "$(epic "$TEMPLATE_EPIC")" in_scope)/$(sec "$(epic "$TEMPLATE_EPIC")" out_of_scope)/$(miss "$(epic "$TEMPLATE_EPIC")")" \
  "the Epic template yields in_scope and out_of_scope, and the empty Scope adds nothing"
assert_eq '["purpose"]' "$(miss "$(epic $'## Purpose\n   \n\n## KPIs\nK')")" \
  "a whitespace-only section is missing"
assert_eq '["purpose"]' "$(miss "$(epic '')")" "an empty description leaves purpose missing"
assert_eq '["purpose"]' "$(miss "$(issue PROJ-4 Epic 1 indeterminate null '{"description":null}')")" \
  "a null description leaves purpose missing"
ADF='{"type":"doc","content":[{"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"Purpose"}]},{"type":"paragraph","content":[{"type":"text","text":"Why it exists."}]}]}'
ADF_EPIC=$(issue PROJ-4 Epic 1 indeterminate null "$(jq -nc --argjson d "$ADF" '{description: $d}')")
assert_eq "$(card_of "$(epic $'## Purpose\nWhy it exists.')" | jq -c .sections)" "$(card_of "$ADF_EPIC" | jq -c .sections)" \
  "an ADF description gives the same sections as its markdown form"

# Required sections: a Purpose-only description against each default.
req_miss() { miss "$(desc_anc PROJ-4 "$1" "$2" null $'## Purpose\nWhy.')"; }
assert_eq '["kpis","out_of_scope","decisions"]' "$(req_miss 'Strategic Initiative' 4)" "Strategic Initiative requires four sections"
assert_eq '["kpis","in_scope","out_of_scope","decisions"]' "$(req_miss Program 3)" "Program requires five sections"
assert_eq '["in_scope","out_of_scope","ends_when"]' "$(req_miss Project 2)" "Project requires four sections"
assert_eq '[]' "$(req_miss Epic 1)" "Epic requires only purpose"
assert_eq '[]' "$(req_miss Theme 5)" "a container of another type name requires only purpose"
assert_eq '["purpose"]' "$(miss "$(desc_anc PROJ-4 Theme 5 null '')")" "the star entry requires purpose of an unlisted container"

hier '{"anchor_type":"Program","required_sections":{"Program":["purpose"]}}'
assert_eq '[]/["in_scope","out_of_scope","ends_when"]' "$(req_miss Program 3)/$(req_miss Project 2)" \
  "config replaces one type whole, and another type keeps its default"
hier '{"required_sections":{"*":["purpose","ends_when"]}}'
assert_eq '["ends_when"]' "$(req_miss Theme 5)" "the star entry covers an unlisted container"
hier '{"required_sections":{"Epic":[]}}'
assert_eq '[]' "$(miss "$(epic '')")" "an empty array requires nothing"
hier '{"required_sections":{"Epic":["ends_when","purpose","kpis"]}}'
assert_eq '["purpose","kpis","ends_when"]' "$(miss "$(epic '')")" "missing lists keys in the canonical order"
new_root

# Done when and Admission test, added for the hierarchy review.
assert_eq '[]' "$(miss "$(desc_anc PROJ-4 Project 2 null $'## Purpose\nP\n## Scope\nS\n## Not doing\nN\n## Done when\nAll issues are done.')")" \
  "a Done when heading fills ends_when"
hier '{"required_sections":{"Epic":["purpose","admission_test"]}}'
assert_eq '[]/["admission_test"]' \
  "$(miss "$(epic $'## Purpose\nP\n## Admission test\nA')")/$(miss "$(epic $'## Purpose\nP')")" \
  "an Admission test section fills admission_test"
assert_eq '"A"' "$(sec "$(epic $'## Purpose\nP\n## Admission rule\nA')" admission_test)" \
  "an Admission rule heading also fills admission_test"
new_root

STORY_ANC=$(issue PROJ-10 Story 0 indeterminate null '{"description":"## Purpose\nP"}')
chk "$(pile "$(arr "$(issue PROJ-30 Sub-task -1 new PROJ-10)")" "$(arr "$STORY_ANC")")"
assert_jq "a level-0 ancestor has no card and raises no card flag" "$OUT" \
  '.cards == {} and ([.issues[0].flags[].flag] | map(select(startswith("ancestor_card") or . == "ancestor_overdue" or . == "ancestor_has_out_of_scope_text")) == [])'
UNUSED=$(desc_anc PROJ-9 Epic 1 null 'x')
chk "$(pile "$(arr "$ST")" "$(arr "$PG" "$PJ" "$EP" "$UNUSED")")"
assert_jq "a card exists only for a container in a chain" "$OUT" \
  '(.cards | keys) == ["PROJ-2","PROJ-3","PROJ-4"]'

CARD_EPIC=$(desc_anc PROJ-4 Epic 1 null $'## Purpose\nP' \
  '{"priority":{"name":"High"},"updated":"2026-10-30T10:00:00.000+0000","duedate":"2026-12-01"}')
assert_jq "a card carries its fields" "$(card_of "$CARD_EPIC")" \
  '.type == "Epic" and .level == 1 and .status == "In Progress" and .status_category == "indeterminate"
   and .priority == "High" and .updated == "2026-10-30T10:00:00.000+0000" and .duedate == "2026-12-01"
   and (.sections | keys) == ["purpose"] and .missing == []'

# --- Card flags ------------------------------------------------------------

EP_OK=$(desc_anc PROJ-4 Epic 1 PROJ-3 $'## Objective\nO')
PJ_BAD=$(desc_anc PROJ-3 Project 2 null $'## Purpose\nP')
PJ_FULL=$(desc_anc PROJ-3 Project 2 null $'## Purpose\nP\n## In scope\n- a\n## Out of scope\n- b\n## Ends when\nWhen done.')
chk "$(pile "$(arr "$ST")" "$(arr "$EP_OK" "$PJ_BAD")")"
assert_eq '["PROJ-3"]' "$(fk PROJ-10 ancestor_card_incomplete)" "ancestor_card_incomplete lists the ancestors with a missing section"
chk "$(pile "$(arr "$ST")" "$(arr "$EP_OK" "$PJ_FULL")")"
assert_eq "none" "$(fk PROJ-10 ancestor_card_incomplete)" "ancestor_card_incomplete stays quiet when every card is complete"

chk "$(pile "$(arr "$ST")" "$(arr "$(desc_anc PROJ-4 Epic 1 null $'## Objective\nO\n## Out of scope\n- no widgets')")")"
assert_eq '["PROJ-4"]' "$(fk PROJ-10 ancestor_has_out_of_scope_text)" "ancestor_has_out_of_scope_text fires when the section holds text"
chk "$(pile "$(arr "$ST")" "$(arr "$(desc_anc PROJ-4 Epic 1 null $'## Out of scope\n\n## Objective\nO')")")"
assert_eq "none" "$(fk PROJ-10 ancestor_has_out_of_scope_text)" "ancestor_has_out_of_scope_text stays quiet for an empty section"
chk "$(pile "$(arr "$ST")" "$(arr "$(desc_anc PROJ-4 Epic 1 null $'## Objective\nO')")")"
assert_eq "none" "$(fk PROJ-10 ancestor_has_out_of_scope_text)" "ancestor_has_out_of_scope_text stays quiet with no section"

# overdue_of DUEDATE [CAT]: the ancestor_overdue keys for an Epic with this due date.
overdue_of() {
  local e
  e=$(issue PROJ-4 Epic 1 "${2:-indeterminate}" null "{\"description\":\"## Objective\\nO\",\"duedate\":\"$1\"}")
  chk "$(pile "$(arr "$ST")" "$(arr "$e")")"
  fk PROJ-10 ancestor_overdue
}
assert_eq '["PROJ-4"]' "$(overdue_of 2026-11-03)" "ancestor_overdue fires for an open container with a past due date"
assert_eq "none" "$(overdue_of 2026-11-03 done)" "ancestor_overdue does not fire for a Done container"
assert_eq "none" "$(overdue_of 2026-11-04)" "ancestor_overdue does not fire for a container due today"
assert_eq "none" "$(overdue_of 2026-11-05)" "ancestor_overdue does not fire for a future due date"
assert_eq "none" "$(overdue_of 2026-13-45)" "ancestor_overdue does not fire for an invalid date"
assert_eq "none" "$(overdue_of 2026-02-30)" "ancestor_overdue does not fire for a date that is not on the calendar"
chk "$(pile "$(arr "$STX1")" '[]')"
assert_eq "none" "$(fk PROJ-14 ancestor_overdue)" "ancestor_overdue does not fire for an external ancestor"

# Silence never changes a verdict: the same pile with and without out-of-scope text.
verdicts_with() {
  local oos="$1"
  chk "$(pile "$(arr "$ST" "$OR" "$STD" "$(issue PROJ-25 Story 0 new PROJ-7)")" \
    "$(arr "$(desc_anc PROJ-2 Program 3 null "$oos")" "$(desc_anc PROJ-3 Project 2 PROJ-2 "$oos")" \
      "$(desc_anc PROJ-4 Epic 1 PROJ-3 "$oos")" "$(desc_anc PROJ-6 Epic 1 PROJ-3 "$oos" '{"status":{"name":"Done","statusCategory":{"key":"done","name":"Done"}}}')" \
      "$(desc_anc PROJ-7 Epic 1 null "$oos")")")"
  printf '%s' "$OUT" | jq -c '[.issues[] | {key, verdict}]'
}
assert_eq "$(verdicts_with $'## Purpose\nP\n## Out of scope\n- no widgets')" \
  "$(verdicts_with $'## Purpose\nP')" "removing every out-of-scope section never changes a verdict"

# --- Hard signals ----------------------------------------------------------

# sigs FIELDS_JSON [TODAY]: the hard_signals of a Story that has these fields.
sigs() {
  align check --today "${2:-$TODAY}" <<<"$(pile "$(arr "$(issue PROJ-10 Story 0 new null "$1")")" '[]')"
  printf '%s' "$OUT" | jq -c '.issues[0].hard_signals'
}
# due_sigs DUE TODAY: the hard_signals of a Story with this due date.
due_sigs() { sigs "{\"duedate\":\"$1\"}" "$2"; }

assert_eq '["priority:High"]' "$(sigs '{"priority":{"name":"High"}}')" "a priority in the list is a signal"
assert_eq '[]' "$(sigs '{"priority":{"name":"Medium"}}')" "a priority outside the list gives no signal"
INC60=$(issue PROJ-60 Incident 0 new PROJ-4)
chk "$(pile "$(arr "$INC60")" "$ANC")"
assert_eq '["type:Incident"]' "$(printf '%s' "$OUT" | jq -c '.issues[0].hard_signals')" "a type in the list is a signal"
hier '{"anchor_type":"Program","hard_signals":{"types":[]}}'
chk "$(pile "$(arr "$INC60")" "$ANC")"
assert_eq '[]' "$(printf '%s' "$OUT" | jq -c '.issues[0].hard_signals')" "an empty types list removes the type signal"
new_root

assert_eq '["due_soon:2026-11-04"]' "$(due_sigs 2026-11-04 2026-11-04)" "a due date of today is due soon"
assert_eq '["due_soon:2026-11-11"]' "$(due_sigs 2026-11-11 2026-11-04)" "a due date on the last day of the window is due soon"
assert_eq '[]' "$(due_sigs 2026-11-12 2026-11-04)" "a due date past the window gives no signal"
hier '{"anchor_type":"Program","hard_signals":{"due_soon_days":0}}'
assert_eq '["due_soon:2026-11-04"]/[]' "$(due_sigs 2026-11-04 2026-11-04)/$(due_sigs 2026-11-05 2026-11-04)" \
  "with due_soon_days 0 only today is due soon"
new_root
assert_eq '["overdue:2026-11-03"]' "$(due_sigs 2026-11-03 2026-11-04)" "a past due date is overdue, and not due soon"
assert_eq '["overdue:2024-03-01"]' "$(due_sigs 2024-03-01 2026-11-04)" "an old due date is overdue"
assert_eq '["due_soon:2024-02-29"]/[]' "$(due_sigs 2024-02-29 2024-02-22)/$(due_sigs 2024-03-01 2024-02-22)" \
  "the window crosses a leap day"
assert_eq '["due_soon:2026-01-04"]/[]' "$(due_sigs 2026-01-04 2025-12-28)/$(due_sigs 2026-01-05 2025-12-28)" \
  "the window crosses a year end"
assert_eq '["overdue:2024-02-29"]' "$(due_sigs 2024-02-29 2024-03-01)" "a leap day is overdue after it"
assert_eq '[]/[]' "$(due_sigs 2026-13-45 2026-11-04)/$(due_sigs 'next week' 2026-11-04)" "an invalid due date gives no signal"
assert_eq '[]/[]/[]' "$(due_sigs 2026-02-30 2026-11-04)/$(due_sigs 2026-02-29 2026-11-04)/$(due_sigs 2026-06-31 2026-11-04)" \
  "a due date that is not a calendar date gives no signal"
assert_eq '["overdue:2024-02-29"]' "$(due_sigs 2024-02-29 2026-11-04)" "a real leap day is a due date"

# link_out PHRASE KEY CAT and link_in PHRASE KEY CAT: an issue link.
link_out() {
  jq -nc --arg ph "$1" --arg k "$2" --arg c "$3" \
    '{type: {name: "Blocks", inward: "is blocked by", outward: $ph},
      outwardIssue: {key: $k, fields: {status: {statusCategory: {key: $c}}}}}'
}
link_in() {
  jq -nc --arg ph "$1" --arg k "$2" --arg c "$3" \
    '{type: {name: "Blocks", inward: "is blocked by", outward: $ph},
      inwardIssue: {key: $k, fields: {status: {statusCategory: {key: $c}}}}}'
}
links_sigs() { sigs "{\"issuelinks\": $1}"; }
assert_eq '["blocks:PROJ-90"]' "$(links_sigs "$(arr "$(link_out blocks PROJ-90 new)")")" "an outward blocks link to an open issue is a signal"
assert_eq '[]' "$(links_sigs "$(arr "$(link_out blocks PROJ-90 done)")")" "a link to a Done issue gives no signal"
assert_eq '["blocks:PROJ-90"]' "$(links_sigs "$(arr "$(link_out Blocks PROJ-90 indeterminate)")")" "the phrase match ignores case"
assert_eq '[]' "$(links_sigs "$(arr "$(link_in blocks PROJ-90 new)")")" "an inward link gives no signal"
hier '{"anchor_type":"Program","hard_signals":{"blocks_phrases":["gates"]}}'
assert_eq '["blocks:PROJ-90"]/[]' \
  "$(links_sigs "$(arr "$(link_out gates PROJ-90 new)")")/$(links_sigs "$(arr "$(link_out blocks PROJ-90 new)")")" \
  "blocks_phrases decides which phrase counts"
new_root

ALL_SIGS=$(issue PROJ-60 Incident 0 new PROJ-4 "$(jq -nc --argjson l "$(arr "$(link_out blocks PROJ-91 new)" "$(link_out blocks PROJ-90 new)")" \
  '{priority: {name: "High"}, duedate: "2026-11-06", issuelinks: $l}')")
chk "$(pile "$(arr "$ALL_SIGS")" "$ANC")"
assert_eq '["priority:High","type:Incident","due_soon:2026-11-06","blocks:PROJ-90","blocks:PROJ-91"]' \
  "$(printf '%s' "$OUT" | jq -c '.issues[0].hard_signals')" "signals list in the pinned order"

# --- Order -----------------------------------------------------------------

# ord KEY: the order of one issue. skey KEY: its sort_key.
ord() { printf '%s' "$OUT" | jq -r --arg k "$1" '.issues[] | select(.key == $k) | .order'; }
skey() { printf '%s' "$OUT" | jq -r --arg k "$1" '.issues[] | select(.key == $k) | .sort_key'; }
# orders KEY...: the orders of these issues, comma separated.
orders() { local k out=""; for k in "$@"; do out="$out${out:+,}$(ord "$k")"; done; printf '%s' "$out"; }
# epic_p KEY PRIORITY [CAT [FIELDS_JSON]]: an Epic with no parent. PRIORITY - is none.
epic_p() {
  local extra="${4:-}"
  [ -n "$extra" ] || extra='{}'
  issue "$1" Epic 1 "${3:-indeterminate}" null \
    "$(jq -nc --arg p "$2" --argjson x "$extra" '(if $p == "-" then {priority: null} else {priority: {name: $p}} end) + $x')"
}
# under_epics KEY=EPIC...: Stories, one per Epic, in a pile with those Epics.
# Usage: ordered_by_epics EPIC_JSON...; prints the orders of PROJ-9N under each.
ordered_by_epics() {
  local epics=("$@") stories=() i=0 e k
  for e in "${epics[@]}"; do
    k=$(printf '%s' "$e" | jq -r .key)
    stories+=("$(issue "PROJ-9$i" Story 0 new "$k")")
    i=$((i + 1))
  done
  chk "$(pile "$(arr "${stories[@]}")" "$(arr "${epics[@]}")")"
  local keys=() j
  for ((j = 0; j < i; j++)); do keys+=("PROJ-9$j"); done
  orders "${keys[@]}"
}

assert_eq '1,1' "$(ordered_by_epics "$(epic_p PROJ-81 Medium)" "$(epic_p PROJ-82 Medium)")" "equal chains share one order"

ORD_HARD=$(issue PROJ-60 Story 0 new null '{"priority":{"name":"High"}}')
chk "$(pile "$(arr "$ORD_HARD" "$ST")" "$ANC")"
assert_jq "an orphan with a hard signal sorts before an aligned issue without one" "$OUT" \
  '(.issues[] | select(.key == "PROJ-60") | .order) < (.issues[] | select(.key == "PROJ-10") | .order)'

chk "$MIXED"
assert_eq "1,2,3,4,5,6,7" "$(orders PROJ-10 PROJ-20 PROJ-25 PROJ-18 PROJ-14 PROJ-12 PROJ-11)" \
  "group order is aligned, anchor, partial, stale, external, intake, orphan"
assert_eq '["PROJ-10","PROJ-20","PROJ-25","PROJ-18","PROJ-14","PROJ-12","PROJ-11"]' "$(printf '%s' "$OUT" | jq -c '[.issues[].key]')" \
  "issues print in order"

assert_eq '1,2' "$(ordered_by_epics "$(epic_p PROJ-81 High)" "$(epic_p PROJ-82 Low)")" "a chain topped by High sorts before one topped by Low"
assert_eq '2,1' "$(ordered_by_epics "$(epic_p PROJ-81 Low)" "$(epic_p PROJ-82 High)")" "the chain top priority, not the order of input, decides"
assert_eq '1,2,3,4' "$(ordered_by_epics "$(epic_p PROJ-81 Lowest)" "$(epic_p PROJ-82 -)" "$(epic_p PROJ-83 Alpha)" "$(epic_p PROJ-84 Zeta)")" \
  "unlisted priorities sort after the listed ones by name, and a missing one sorts before a named one"
assert_eq '2,1' "$(ordered_by_epics "$(epic_p PROJ-81 Foobar)" "$(epic_p PROJ-82 Foo)")" "Foo sorts before Foobar"
hier '{"anchor_type":"Program","priority_order":["Low","High"]}'
assert_eq '1,2' "$(ordered_by_epics "$(epic_p PROJ-81 Low)" "$(epic_p PROJ-82 High)")" "config priority_order changes the rank"
new_root
assert_eq '1,2' "$(ordered_by_epics "$(epic_p PROJ-81 Medium indeterminate)" "$(epic_p PROJ-82 Medium new)")" "an in-progress chain top sorts before a to-do one"

assert_eq '2,1,3' "$(ordered_by_epics "$(epic_p PROJ-81 Medium indeterminate '{"duedate":"2026-12-01"}')" \
  "$(epic_p PROJ-82 Medium indeterminate '{"duedate":"2026-11-20"}')" "$(epic_p PROJ-83 Medium)")" \
  "the earlier open container date sorts first, and a dated chain sorts before an undated one"
DONE_E1=$(epic_p PROJ-81 Medium done '{"duedate":"2026-11-01"}')
DONE_E2=$(epic_p PROJ-82 Medium done)
chk "$(pile "$(arr "$(issue PROJ-91 Story 0 done PROJ-81)" "$(issue PROJ-92 Story 0 done PROJ-82)")" "$(arr "$DONE_E1" "$DONE_E2")")"
assert_eq "$(skey PROJ-92)" "$(skey PROJ-91)" "a Done container's date is ignored"
chk "$MID"
assert_eq "9999-12-31" "$(skey PROJ-15 | jq -Rr 'split("\u0001") | .[4]')" "an external ancestor adds no date"

chk "$(pile "$(arr "$PG" "$PG2")" "$(arr "$SI")")"
assert_eq "2,1" "$(orders PROJ-2 PROJ-20)" "an issue with no ancestor sorts after one with an ancestor in its group"

chk "$(pile "$(arr "$(issue PROJ-71 Story 0 new null)" "$(issue PROJ-72 Story 0 new null '{"priority":{"name":"Low"}}')")" '[]')"
assert_eq "1,2" "$(orders PROJ-71 PROJ-72)" "the own priority breaks the last tie"

TIES=$(arr "$(issue PROJ-71 Story 0 new null)" "$(issue PROJ-72 Story 0 new null)" "$(issue PROJ-73 Story 0 new null)" \
  "$(issue PROJ-74 Story 0 new null '{"priority":{"name":"Low"}}')" "$(issue PROJ-75 Story 0 new null '{"priority":{"name":"Lowest"}}')")
chk "$(pile "$TIES" '[]')"
assert_eq "[1,1,1,2,3]" "$(printf '%s' "$OUT" | jq -c '[.issues[].order]')" "equal keys share one order, and orders are dense"

chk "$(pile "$(arr "$(issue PROJ-10 Story 0 new null)" "$(issue PROJ-9 Story 0 new null)")" '[]')"
assert_eq "$(skey PROJ-9)/$(ord PROJ-9)/PROJ-9" "$(skey PROJ-10)/$(ord PROJ-10)/$(printf '%s' "$OUT" | jq -r '.issues[0].key')" \
  "the key is not in the sort_key, and the key orders ties for print"

chk "$(pile "$(arr "$ST")" "$ANC")"
assert_jq "the sort_key layout holds six components for an aligned Story" "$OUT" \
  '.issues[0].sort_key == "1\u00010\u0001102\u00010\u00019999-12-31\u0001102"'
chk "$(pile "$(arr "$OR")" '[]')"
assert_jq "the sort_key layout holds six components for an orphan" "$OUT" \
  '.issues[0].sort_key == "1\u00016\u00013\u00013\u00019999-12-31\u0001102"'

chk "$MIXED"; FORWARD="$OUT"
chk "$(printf '%s' "$MIXED" | jq -c '.issues |= reverse')"
assert_eq "$FORWARD" "$OUT" "order does not depend on input order"
chk "$MIXED"
assert_eq "$FORWARD" "$OUT" "the same input twice gives identical bytes"

# --- Never hide ------------------------------------------------------------

EPO2=$(issue PROJ-7 Epic 1 indeterminate null)
TWELVE=$(pile "$(arr "$ST" "$OR" "$SU" "$STX1" "$STD" "$PG2" "$(issue PROJ-25 Story 0 new PROJ-7)" \
  "$(issue PROJ-61 Story 0 new null '{"priority":{"name":"High"}}')" \
  "$(issue PROJ-62 Incident 0 new PROJ-4)" \
  "$(issue PROJ-63 Story 0 new PROJ-7 '{"duedate":"2026-11-01"}')" \
  "$(issue PROJ-64 Story 0 indeterminate PROJ-6 "$(jq -nc --argjson l "$(arr "$(link_out blocks PROJ-90 new)")" '{issuelinks: $l}')")" \
  "$(issue PROJ-65 Story 0 new PROJ-4 '{"duedate":"2026-11-06"}')")" \
  "$(arr "$PG" "$PJ" "$EP" "$EPD" "$SI" "$EPO2")")
chk "$TWELVE"
assert_eq "0" "$RC" "the twelve-issue pile exits 0"
assert_jq "every input key appears exactly once" "$OUT" \
  '([.issues[].key] | sort) == (["PROJ-10","PROJ-11","PROJ-12","PROJ-14","PROJ-18","PROJ-20","PROJ-25","PROJ-61","PROJ-62","PROJ-63","PROJ-64","PROJ-65"] | sort)'
assert_jq "a hard-signal issue never sorts below an issue without one" "$OUT" \
  '([.issues[] | select(.hard_signals | length > 0) | .order] | max)
   < ([.issues[] | select(.hard_signals | length == 0) | .order] | min)'
assert_jq "the pile holds five hard-signal issues" "$OUT" '[.issues[] | select(.hard_signals | length > 0)] | length == 5'

sort_keys_with() {
  local oos="$1"
  chk "$(printf '%s' "$TWELVE" | jq -c --arg d "$oos" '.ancestors |= map(.fields.description = $d)')"
  printf '%s' "$OUT" | jq -c '[.issues[] | {key, sort_key}]'
}
assert_eq "$(sort_keys_with $'## Purpose\nP\n## Out of scope\n- no widgets')" "$(sort_keys_with $'## Purpose\nP')" \
  "removing every out-of-scope section never changes a sort_key"

align_finish
