#!/usr/bin/env bash
# Tests for jw-review.sh plan: the step that checks the proposals of the skill against
# the report and prints the plan that project 2 will apply. The skill writes proposals as
# small JSON. plan assigns the ids and refuses anything that the closed vocabulary or the
# report does not support. Each refusal exits 2 and names the proposal.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

TODAY=2026-11-06
new_root
hier '{"anchor_type":"Program"}'
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# A site: a project, three epics under it, a program, and a few stories.
P_PROJECT=$(rissue PROJ-900 Project 2 indeterminate)
P_READY=$(rissue PROJ-901 Epic 1 indeterminate "$(par PROJ-900 Project 2 indeterminate)")
P_BUSY=$(rissue PROJ-902 Epic 1 indeterminate "$(par PROJ-900 Project 2 indeterminate)")
P_EMPTY=$(rissue PROJ-903 Epic 1 indeterminate "$(par PROJ-900 Project 2 indeterminate)")
P_PROGRAM=$(rissue PROJ-904 Program 3 new)
K910=$(rissue PROJ-910 Story 0 new "$(par PROJ-902 Epic 1 indeterminate)")
K911=$(rissue PROJ-911 Story 0 new "$(par PROJ-902 Epic 1 indeterminate)")
ORPH=$(rissue PROJ-912 Story 0 new)
CLOSED_KID=$(rissue PROJ-920 Story 0 done "$(par PROJ-901 Epic 1 indeterminate)")
printf '%s\n' "$(chk_input "$(arr "$P_PROJECT" "$P_READY" "$P_BUSY" "$P_EMPTY" "$P_PROGRAM")" "$(arr "$K910" "$K911" "$ORPH")" '[]' "$(arr "$CLOSED_KID")")" > "$T/in.json"
review check --today "$TODAY" "$T/in.json"
printf '%s\n' "$OUT" > "$T/report.json"
REPORT="$OUT"
assert_jq "the fixture report has two act findings" "$REPORT" \
  '[.findings[] | select(.level == "act") | "\(.code):\(.key)"] == ["ready-to-close:PROJ-901","empty-container:PROJ-903"]'

# plan_run PROPOSALS_JSON [ARGS...]: run plan on the fixture report. Sets OUT, ERR, and RC.
plan_run() {
  printf '%s\n' "$1" > "$T/props.json"
  shift_args=("${@:2}")
  review plan --report "$T/report.json" --proposals "$T/props.json" ${shift_args[@]+"${shift_args[@]}"}
}

# rejects DESC PROPOSALS_JSON PHRASE: plan exits 2, and the message holds PHRASE.
rejects() {
  local got
  plan_run "$2"
  case "$ERR" in *"$3"*) got=named ;; *) got="$ERR" ;; esac
  assert_eq "2/named" "$RC/$got" "$1"
}

# prop KIND TITLE EVIDENCE_JSON ACTIONS_JSON: one proposal as JSON.
prop() {
  jq -nc --arg k "$1" --arg t "$2" --argjson e "$3" --argjson a "$4" \
    '{kind: $k, title: $t, rationale: "Because.", evidence: $e, actions: $a}'
}

CLOSE_READY=$(prop close "Close 901" '["PROJ-901"]' '[{"action":"transition","issue":"PROJ-901","to":"Done"}]')
MOVE_ORPH=$(prop move "Adopt 912" '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":"PROJ-902"}]')
CREATE_NEW=$(prop create "New epic" '["PROJ-912"]' '[
  {"action":"create-container","ref":"new-1","type":"Epic","summary":"A new epic","parent":"PROJ-900","description":"## Purpose\nP","adopt":["PROJ-912"]},
  {"action":"move","issue":"PROJ-911","from":"PROJ-902","to":"@new-1"}]')
EDIT_EMPTY=$(prop edit "Edit 903" '["PROJ-903"]' '[{"action":"edit-description","issue":"PROJ-903","text":"## Purpose\nNew text","expect_updated":"2026-11-06T00:00:00.000+0000"}]')
LABEL_EMPTY=$(prop label "Mark 903" '["PROJ-903"]' '[{"action":"label","issue":"PROJ-903","add":["catch-all"],"remove":[]}]')

# --- One accepted case for each action --------------------------------------------------------

plan_run "[$CLOSE_READY]"
assert_eq "0" "$RC" "a transition of a container with no open child is accepted"
plan_run "[$MOVE_ORPH]"
assert_eq "0" "$RC" "a move of a story into an epic is accepted"
plan_run "[$CREATE_NEW]"
assert_eq "0" "$RC" "a create-container, with a move into @new-1 after it, is accepted"
plan_run "[$EDIT_EMPTY]"
assert_eq "0" "$RC" "an edit-description with the right expect_updated is accepted"
plan_run "[$LABEL_EMPTY]"
assert_eq "0" "$RC" "a label action is accepted"

CLOSE_BUSY_OK=$(prop close "Close 902" '["PROJ-902"]' '[
  {"action":"transition","issue":"PROJ-910","to":"Done"},
  {"action":"move","issue":"PROJ-911","from":"PROJ-902","to":"PROJ-901"},
  {"action":"transition","issue":"PROJ-902","to":"Done"}]')
plan_run "[$CLOSE_BUSY_OK]"
assert_eq "0" "$RC" "closing a container after the same proposal closes one child and moves the other is accepted"
BACKLOG=$(prop close "Backlog 902" '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-902","to":"Backlog"}]')
plan_run "[$BACKLOG]"
assert_eq "0" "$RC" "a move to Backlog needs no child check"
EPIC_UP=$(prop move "Epic into project" '["PROJ-901"]' '[{"action":"move","issue":"PROJ-901","from":"PROJ-900","to":"PROJ-900"}]')
plan_run "[$EPIC_UP]"
assert_eq "0" "$RC" "a move of an epic into a project, one level up, is accepted"

# --- The output --------------------------------------------------------------------------------------

plan_run "[$LABEL_EMPTY,$CLOSE_READY,$EDIT_EMPTY,$MOVE_ORPH,$CREATE_NEW]"
FORWARD="$OUT"
assert_jq "the plan names its versions, the project, and the date" "$FORWARD" \
  '.plan_version == 1 and .vocab == 1 and .project == "PROJ" and .today == "2026-11-06"'
assert_jq "the plan sorts by kind, and the ids run from P1" "$FORWARD" \
  '[.proposals[] | "\(.id):\(.kind)"] == ["P1:close","P2:move","P3:create","P4:edit","P5:label"]'
assert_jq "the plan copies the counts of the report" "$FORWARD" '.counts == '"$(printf '%s' "$REPORT" | jq -c .counts)"
assert_jq "the plan lists the findings as references" "$FORWARD" \
  '.findings[0] == {code: "ready-to-close", level: "act", key: "PROJ-901"}'
plan_run "[$CREATE_NEW,$MOVE_ORPH,$EDIT_EMPTY,$CLOSE_READY,$LABEL_EMPTY]"
assert_eq "$FORWARD" "$OUT" "the same proposals in another order give the same bytes, and the same ids"
assert_eq "$(printf '%s' "$FORWARD" | jq -S -c .)" "$FORWARD" "the plan is compact JSON with sorted keys"

# Two proposals of one kind sort by the first evidence key, then by title.
M1=$(prop move "Zeta" '["PROJ-912"]' '[]')
M2=$(prop move "Alpha" '["PROJ-912"]' '[]')
M3=$(prop move "Beta" '["PROJ-911"]' '[]')
plan_run "[$M1,$M2,$M3]"
assert_jq "proposals of one kind sort by evidence key, then title" "$OUT" '[.proposals[] | "\(.id):\(.title)"] == ["P1:Beta","P2:Alpha","P3:Zeta"]'
EV1=$(prop move "Same" '["PROJ-912","PROJ-911"]' '[]')
plan_run "[$EV1]"
assert_jq "the evidence list is sorted, so its first key is the lowest" "$OUT" '.proposals[0].evidence == ["PROJ-911","PROJ-912"]'

# uncovered_act lists the act findings that no proposal cites.
plan_run "[$CLOSE_READY]"
assert_jq "an act finding with no proposal stays visible" "$OUT" \
  '.uncovered_act == [{code: "empty-container", key: "PROJ-903", type: "Epic", summary: "Summary of PROJ-903"}]'
plan_run "[$CLOSE_READY,$EDIT_EMPTY]"
assert_jq "an act finding that a proposal cites is covered" "$OUT" '.uncovered_act == []'
plan_run "[]"
assert_eq "0" "$RC" "no proposal at all is a plan"
assert_jq "and every act finding is uncovered" "$OUT" '(.uncovered_act | length) == 2 and .proposals == []'

# --- md ---------------------------------------------------------------------------------------------------

plan_run "[$LABEL_EMPTY,$CLOSE_READY,$EDIT_EMPTY,$MOVE_ORPH,$CREATE_NEW]" --format md
MD="$OUT"
assert_eq "0" "$RC" "--format md exits 0"
MISSING=""
for id in P1 P2 P3 P4 P5; do printf '%s\n' "$MD" | grep -q "$id" || MISSING="$MISSING $id"; done
for k in $(printf '%s' "$REPORT" | jq -r '.findings[].key'); do printf '%s\n' "$MD" | grep -q "$k" || MISSING="$MISSING $k"; done
assert_eq "" "$MISSING" "the md plan mentions every proposal id and every finding key"
assert_eq "yes" "$(printf '%s\n' "$MD" | grep -q 'A new epic' && printf '%s\n' "$MD" | grep -q 'New text' && echo yes || echo no)" \
  "the md plan shows the summary of a new container and the text of an edit"
plan_run "[$CLOSE_READY]" --format md
assert_eq "yes" "$(printf '%s\n' "$OUT" | grep -q 'PROJ-903' && echo yes || echo no)" "the md plan lists an uncovered act finding"
plan_run "[$CLOSE_READY]" --format json
assert_eq "0" "$RC" "--format json is the default format, given by name"
plan_run "[$CLOSE_READY]" --format xml
assert_eq "2" "$RC" "an unknown format exits 2"

# --- Rejections: the proposal, its evidence, and its actions ------------------------------------------------

rejects "evidence with a key that is not in the report" \
  "[$(prop move 'Bad evidence' '["PROJ-999"]' '[]')]" 'proposal "Bad evidence": evidence key "PROJ-999" is not in the report'
rejects "an action on a key that is not in the report" \
  "[$(prop move 'Bad issue' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-998","from":null,"to":"PROJ-902"}]')]" 'proposal "Bad issue": "PROJ-998" is not in the report'
rejects "an action outside the vocabulary" \
  "[$(prop move 'Bad action' '["PROJ-912"]' '[{"action":"delete","issue":"PROJ-912"}]')]" 'proposal "Bad action": action "delete" is outside the vocabulary'
rejects "an action with no name" \
  "[$(prop move 'No action' '["PROJ-912"]' '[{"issue":"PROJ-912"}]')]" 'proposal "No action"'
rejects "a kind outside the five" \
  "[$(prop erase 'Bad kind' '["PROJ-912"]' '[]')]" 'proposal "Bad kind": kind must be one of close, move, create, edit, label, none'
rejects "a proposal with no evidence" \
  "[$(prop move 'No evidence' '[]' '[]')]" 'proposal "No evidence": evidence must be a list of at least one key'
rejects "a proposal with no title" \
  '[{"kind":"move","title":"","rationale":"x","evidence":["PROJ-912"],"actions":[]}]' 'proposal #1: title must be a non-empty string'
rejects "a proposals file that is not a list" '{"kind":"move"}' 'the proposals must be a list'
rejects "actions that are not a list" \
  '[{"kind":"move","title":"Odd","rationale":"x","evidence":["PROJ-912"],"actions":"none"}]' 'proposal "Odd": actions must be a list'

# --- Rejections: move ----------------------------------------------------------------------------------------------

rejects "a move of a story to a project, two levels up" \
  "[$(prop move 'Too high' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":"PROJ-900"}]')]" \
  'proposal "Too high": move of PROJ-912 (level 0) to PROJ-900 (level 2): the target must be exactly one level above'
rejects "a move of an epic to an epic, the same level" \
  "[$(prop move 'Same level' '["PROJ-901"]' '[{"action":"move","issue":"PROJ-901","from":"PROJ-900","to":"PROJ-902"}]')]" \
  'proposal "Same level": move of PROJ-901 (level 1) to PROJ-902 (level 1)'
rejects "a move with a null target" \
  "[$(prop move 'Null target' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":null}]')]" \
  'proposal "Null target": a move needs a container in to'
rejects "a move to a container that is not in the report" \
  "[$(prop move 'Unknown target' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":"PROJ-997"}]')]" \
  'proposal "Unknown target": "PROJ-997" is not an open container in the report'
rejects "a move to a story, which is no container" \
  "[$(prop move 'To story' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":"PROJ-910"}]')]" \
  'proposal "To story": "PROJ-910" is not an open container in the report'
rejects "a move whose from is not a key or null" \
  "[$(prop move 'Bad from' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":5,"to":"PROJ-902"}]')]" \
  'proposal "Bad from": from must be a key or null'

# --- Rejections: create-container and @ref -----------------------------------------------------------------------------

mk() { jq -nc --argjson o "$1" '{action: "create-container", ref: "new-1", type: "Epic", summary: "S", parent: "PROJ-900", description: "D", adopt: []} + $o'; }
rejects "a new epic under an epic" \
  "[$(prop create 'Epic under epic' '["PROJ-912"]' "[$(mk '{"parent":"PROJ-902"}')]")]" \
  'proposal "Epic under epic": parent PROJ-902 (level 1) is not exactly one level above Epic (level 1)'
rejects "a new epic under a program, two levels up" \
  "[$(prop create 'Epic under program' '["PROJ-912"]' "[$(mk '{"parent":"PROJ-904"}')]")]" \
  'proposal "Epic under program": parent PROJ-904 (level 3) is not exactly one level above Epic (level 1)'
rejects "a new epic with no parent while a type above it exists" \
  "[$(prop create 'No parent' '["PROJ-912"]' "[$(mk '{"parent":null}')]")]" \
  'proposal "No parent": a parent is needed, because the type Epic has a type above it'
rejects "a new container of a type with level 0" \
  "[$(prop create 'Story type' '["PROJ-912"]' "[$(mk '{"type":"Story"}')]")]" \
  'proposal "Story type": type "Story" is not a container type'
rejects "a new container of an unknown type" \
  "[$(prop create 'Unknown type' '["PROJ-912"]' "[$(mk '{"type":"Nonesuch"}')]")]" \
  'proposal "Unknown type": type "Nonesuch" is not a container type'
rejects "a ref that is not a name" \
  "[$(prop create 'Bad ref' '["PROJ-912"]' "[$(mk '{"ref":"1 bad"}')]")]" 'proposal "Bad ref": ref must be a name'
rejects "a ref created twice" \
  "[$(prop create 'Twice' '["PROJ-912"]' "[$(mk '{}'),$(mk '{}')]")]" 'proposal "Twice": ref "new-1" is created twice'
rejects "a new container with no summary" \
  "[$(prop create 'No summary' '["PROJ-912"]' "[$(mk '{"summary":""}')]")]" 'proposal "No summary": summary must be a non-empty string'
rejects "adopting an issue of the wrong level" \
  "[$(prop create 'Adopt wrong' '["PROJ-912"]' "[$(mk '{"adopt":["PROJ-901"]}')]")]" \
  'proposal "Adopt wrong": PROJ-901 (level 1) cannot move into a new Epic'
rejects "adopting an issue that is not in the report" \
  "[$(prop create 'Adopt unknown' '["PROJ-912"]' "[$(mk '{"adopt":["PROJ-996"]}')]")]" 'proposal "Adopt unknown": "PROJ-996" is not in the report'
rejects "a move to a ref that no earlier action creates" \
  "[$(prop move 'Early ref' '["PROJ-912"]' '[{"action":"move","issue":"PROJ-912","from":null,"to":"@new-9"}]')]" \
  'proposal "Early ref": @new-9 is not created by an earlier action'
# The create proposal sorts after the move proposal, so the move reaches the ref too early.
rejects "a move to a ref that a proposal of a later kind creates" \
  "[$(prop move 'Move first' '["PROJ-911"]' '[{"action":"move","issue":"PROJ-911","from":"PROJ-902","to":"@new-1"}]'),$(prop create 'Create later' '["PROJ-912"]' "[$(mk '{}')]")]" \
  'proposal "Move first": @new-1 is not created by an earlier action'
rejects "a move to a ref of the wrong level" \
  "[$(prop create 'Ref level' '["PROJ-912"]' "[$(mk '{}'),{\"action\":\"move\",\"issue\":\"PROJ-901\",\"from\":\"PROJ-900\",\"to\":\"@new-1\"}]")]" \
  'proposal "Ref level": move of PROJ-901 (level 1) to @new-1 (level 1)'
NEWPROJ=$(mk '{"ref":"p-1","type":"Project","parent":"PROJ-904"}')
plan_run "[$(prop create 'Project then epic' '["PROJ-912"]' "[$NEWPROJ,$(mk '{"parent":"@p-1"}')]")]"
assert_eq "0" "$RC" "a new epic under a new project in the same proposal is accepted"
NEWTOP=$(mk '{"type":"Strategic Initiative","parent":null}')
plan_run "[$(prop create 'Top type' '["PROJ-912"]' "[$NEWTOP]")]"
assert_eq "0" "$RC" "a container of the highest type needs no parent"

# --- Rejections: edit, transition, label -------------------------------------------------------------------------------------

rejects "an edit whose expect_updated differs from the report" \
  "[$(prop edit 'Stale edit' '["PROJ-903"]' '[{"action":"edit-description","issue":"PROJ-903","text":"T","expect_updated":"2026-01-01T00:00:00.000+0000"}]')]" \
  'proposal "Stale edit": expect_updated of PROJ-903 does not match the report'
rejects "an edit with no expect_updated" \
  "[$(prop edit 'No stamp' '["PROJ-903"]' '[{"action":"edit-description","issue":"PROJ-903","text":"T"}]')]" 'proposal "No stamp": expect_updated must be a string'
rejects "an edit with no text" \
  "[$(prop edit 'No text' '["PROJ-903"]' '[{"action":"edit-description","issue":"PROJ-903","text":"","expect_updated":"x"}]')]" 'proposal "No text": text must be a non-empty string'
rejects "a transition to a status outside the three" \
  "[$(prop close 'Bad status' '["PROJ-901"]' '[{"action":"transition","issue":"PROJ-901","to":"Wontfix"}]')]" 'proposal "Bad status": to must be Done, Declined, or Backlog'
rejects "a transition with a resolution that is not text" \
  "[$(prop close 'Bad resolution' '["PROJ-901"]' '[{"action":"transition","issue":"PROJ-901","to":"Done","resolution":5}]')]" 'proposal "Bad resolution": resolution must be a string'
rejects "a transition to Done for a container with open children" \
  "[$(prop close 'Open kids' '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-902","to":"Done"}]')]" \
  'proposal "Open kids": PROJ-902 has an open child, PROJ-910. Move it or close it first in the same proposal'
rejects "a transition to Declined for a container with open children" \
  "[$(prop close 'Declined kids' '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-902","to":"Declined"}]')]" \
  'proposal "Declined kids": PROJ-902 has an open child, PROJ-910'
rejects "a close that handles only one of two open children" \
  "[$(prop close 'Half done' '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-910","to":"Done"},{"action":"transition","issue":"PROJ-902","to":"Done"}]')]" \
  'proposal "Half done": PROJ-902 has an open child, PROJ-911'
rejects "a close that handles the children in another proposal" \
  "[$(prop close 'Parent only' '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-902","to":"Done"}]'),$(prop move 'Kids apart' '["PROJ-910"]' '[{"action":"move","issue":"PROJ-910","from":"PROJ-902","to":"PROJ-901"}]')]" \
  'proposal "Parent only": PROJ-902 has an open child, PROJ-910'
rejects "a close that handles a child after the parent" \
  "[$(prop close 'Late kids' '["PROJ-902"]' '[{"action":"transition","issue":"PROJ-902","to":"Done"},{"action":"transition","issue":"PROJ-910","to":"Done"},{"action":"transition","issue":"PROJ-911","to":"Done"}]')]" \
  'proposal "Late kids": PROJ-902 has an open child, PROJ-910'
rejects "a label action that changes nothing" \
  "[$(prop label 'Empty label' '["PROJ-903"]' '[{"action":"label","issue":"PROJ-903","add":[],"remove":[]}]')]" 'proposal "Empty label": a label action needs at least one label to add or remove'
rejects "a label list that is not text" \
  "[$(prop label 'Bad label' '["PROJ-903"]' '[{"action":"label","issue":"PROJ-903","add":[5],"remove":[]}]')]" 'proposal "Bad label": add must be a list of strings'

# --- Bad calls ----------------------------------------------------------------------------------------------------------------------

review plan --proposals "$T/props.json"
assert_eq "2/jw-review.sh: plan needs --report FILE" "$RC/$ERR" "plan with no report exits 2"
review plan --report "$T/report.json"
assert_eq "2/jw-review.sh: plan needs --proposals FILE" "$RC/$ERR" "plan with no proposals exits 2"
review plan --report "$T/report.json" --proposals "$T/absent.json"
assert_eq "2/jw-review.sh: cannot read $T/absent.json" "$RC/$ERR" "an unreadable proposals file exits 2"
review plan --report "$T/report.json" --proposals "$T/props.json" --bogus
assert_eq "2" "$RC" "an unknown flag exits 2"
review plan --report "$T/report.json" --report "$T/report.json" --proposals "$T/props.json"
assert_eq "2" "$RC" "--report twice exits 2"
printf '%s\n' "$REPORT" | jq -c '.meta.applies = false' > "$T/na.json"
review plan --report "$T/na.json" --proposals "$T/props.json"
assert_eq "2/jw-review.sh: the report does not apply: the site has no type above the Epic level" "$RC/$ERR" "a report that does not apply exits 2"
printf '{"meta":{"applies":true}}' > "$T/short.json"
review plan --report "$T/short.json" --proposals "$T/props.json"
assert_eq "2/jw-review.sh: the report has no findings key" "$RC/$ERR" "a report with no findings exits 2"

# --- Cases from the mutation audit ------------------------------------------------------------------------------

# A report that is no object, or that has no meta, is no report.
printf '[1]' > "$T/arr-report.json"
review plan --report "$T/arr-report.json" --proposals "$T/props.json"
assert_eq "2/jw-review.sh: the report must be one JSON object" "$RC/$ERR" "a report that is an array exits 2"
printf '{}' > "$T/empty-report.json"
review plan --report "$T/empty-report.json" --proposals "$T/props.json"
assert_eq "2/jw-review.sh: the report must be one JSON object" "$RC/$ERR" "a report with no meta exits 2"

# Every action is an object with a name.
rejects "an action that is a bare string" \
  "[$(prop move 'String action' '["PROJ-912"]' '["move"]')]" 'proposal "String action": every action needs an action name'
rejects "an action with no name, by its whole message" \
  "[$(prop move 'No action name' '["PROJ-912"]' '[{"issue":"PROJ-912"}]')]" 'proposal "No action name": every action needs an action name'

# A site whose types skip a level: a container of the type just below the gap needs no parent.
GAPPED=$(chk_input "$(arr "$(rissue PROJ-950 Epic 1 new)")" '[]' | jq -c '.types = [{"name":"Epic","hierarchyLevel":1},{"name":"Program","hierarchyLevel":3},{"name":"Story","hierarchyLevel":0}]')
printf '%s\n' "$GAPPED" > "$T/gap-in.json"
review check --today "$TODAY" "$T/gap-in.json"
printf '%s\n' "$OUT" > "$T/gap-report.json"
printf '%s\n' "[$(prop create 'Gap epic' '["PROJ-950"]' "[$(mk '{"parent":null}')]")]" > "$T/gap-props.json"
review plan --report "$T/gap-report.json" --proposals "$T/gap-props.json"
assert_eq "0" "$RC" "a type with no type exactly one level above it needs no parent"
printf '%s\n' "[$(prop create 'Gap program' '["PROJ-950"]' "[$(mk '{"type":"Program","parent":"PROJ-950"}')]")]" > "$T/gap-props2.json"
review plan --report "$T/gap-report.json" --proposals "$T/gap-props2.json"
assert_eq "2" "$RC" "a program under an epic is refused, because the epic is below it"

# The md plan shows each action in full.
FULL=$(prop create 'Full' '["PROJ-912"]' '[
  {"action":"create-container","ref":"new-1","type":"Epic","summary":"A new epic","parent":"PROJ-900","description":"## Purpose\nP","adopt":["PROJ-912"]},
  {"action":"create-container","ref":"new-2","type":"Epic","summary":"Bare epic","parent":"PROJ-900","description":"","adopt":[]},
  {"action":"move","issue":"PROJ-911","from":"PROJ-902","to":"@new-1"}]')
RES=$(prop close 'Resolved' '["PROJ-901"]' '[{"action":"transition","issue":"PROJ-901","to":"Declined","resolution":"Wont Do"}]')
PLAIN=$(prop close 'Plain' '["PROJ-903"]' '[{"action":"transition","issue":"PROJ-903","to":"Backlog"}]')
plan_run "[$FULL,$RES,$PLAIN,$LABEL_EMPTY,$EDIT_EMPTY,$MOVE_ORPH]" --format md
MD="$OUT"
md_has() { assert_eq "ok" "$(printf '%s\n' "$MD" | grep -qF -- "$2" && echo ok || echo "missing: $2")" "$1"; }
md_has "md shows a created container with its type, summary, parent, and adopted issues" 'create-container new-1: Epic "A new epic" under PROJ-900, adopting PROJ-912'
md_has "md shows the description of a created container as a quote" '    > ## Purpose'
md_has "md shows a created container with no adopt and no description in one line" 'create-container new-2: Epic "Bare epic" under PROJ-900'
assert_eq "no" "$(printf '%s\n' "$MD" | grep -F 'new-2' | grep -q 'adopting' && echo yes || echo no)" "md says nothing about adopting when the list is empty"
md_has "md shows a move" 'move PROJ-911 from PROJ-902 to @new-1'
md_has "md shows a transition with its resolution" 'transition PROJ-901 to Declined with resolution Wont Do'
md_has "md shows a transition with no resolution" 'transition PROJ-903 to Backlog'
assert_eq "no" "$(printf '%s\n' "$MD" | grep -F 'transition PROJ-903' | grep -q 'resolution' && echo yes || echo no)" "md says nothing about a resolution that the action lacks"
md_has "md shows a label action" 'label PROJ-903: add [catch-all], remove []'
md_has "md shows an edit with its stamp and its text" 'edit-description PROJ-903 (expect updated 2026-11-06T00:00:00.000+0000)'
md_has "md quotes the text of an edit" '    > New text'
md_has "md shows a move of an orphan with no parent" 'move PROJ-912 from no parent to PROJ-902'

# --- The stamp of an edit is checked for a child too (review finding I1) ---------------------------------------------

rejects "an edit of a child whose expect_updated differs from the report" \
  "[$(prop edit 'Stale child edit' '["PROJ-910"]' '[{"action":"edit-description","issue":"PROJ-910","text":"T","expect_updated":"2026-01-01T00:00:00.000+0000"}]')]" \
  'proposal "Stale child edit": expect_updated of PROJ-910 does not match the report'
plan_run "[$(prop edit 'Child edit' '["PROJ-910"]' '[{"action":"edit-description","issue":"PROJ-910","text":"T","expect_updated":"2026-11-06T00:00:00.000+0000"}]')]"
assert_eq "0" "$RC" "an edit of a child with the right stamp is accepted"

# --- covers and the none kind (review findings I3 and I4) ---------------------------------------------------------

# A container with two act findings: empty, and with no description.
TWO=$(rissue PROJ-905 Epic 1 indeterminate "$(par PROJ-900 Project 2 indeterminate)" '{"description":null}')
printf '%s\n' "$(chk_input "$(arr "$P_PROJECT" "$TWO")" '[]')" > "$T/two-in.json"
review check --today "$TODAY" "$T/two-in.json"
printf '%s\n' "$OUT" > "$T/two-report.json"
assert_jq "the second report has two act findings on one key" "$OUT" \
  '[.findings[] | select(.level == "act" and .key == "PROJ-905") | .code] == ["empty-container", "missing-section"]'
two_run() { printf '%s\n' "$1" > "$T/two-props.json"; review plan --report "$T/two-report.json" --proposals "$T/two-props.json" ${2:+"$2"} ${3:+"$3"}; }

two_run "[$(prop none 'Keep 905' '["PROJ-905"]' '[]')]"
assert_eq "2" "$RC" "a proposal that cites a key with several act findings and has no covers is refused"
case "$ERR" in
  'jw-review.sh: proposal "Keep 905": PROJ-905 has several act findings (empty-container, missing-section). List the codes that the proposal answers in covers') G=named ;;
  *) G="$ERR" ;;
esac
assert_eq "named" "$G" "the message names the key and its codes"

COVER_ONE=$(jq -nc '{kind:"none", title:"Keep 905", rationale:"The owner keeps it empty on purpose.", evidence:["PROJ-905"], covers:["empty-container"], actions:[]}')
two_run "[$COVER_ONE]"
assert_eq "0" "$RC" "a proposal with covers is accepted"
assert_jq "a covered code leaves the other act finding uncovered" "$OUT" \
  '.uncovered_act == [{code: "missing-section", key: "PROJ-905", type: "Epic", summary: "Summary of PROJ-905"}]'
assert_jq "the plan keeps covers, sorted" "$OUT" '.proposals[0].covers == ["empty-container"]'
COVER_BOTH=$(jq -nc '{kind:"none", title:"Keep 905", rationale:"r", evidence:["PROJ-905"], covers:["missing-section","empty-container"], actions:[]}')
two_run "[$COVER_BOTH]"
assert_jq "covers that name both codes leave nothing uncovered" "$OUT" '.uncovered_act == [] and .proposals[0].covers == ["empty-container","missing-section"]'
COVER_BAD=$(jq -nc '{kind:"none", title:"Bad covers", rationale:"r", evidence:["PROJ-905"], covers:["stale"], actions:[]}')
two_run "[$COVER_BAD]"
assert_eq "2/jw-review.sh: proposal \"Bad covers\": covers \"stale\" is not an act finding on the evidence keys" "$RC/$ERR" "covers that names a code with no act finding on the keys is refused"
COVER_STR=$(jq -nc '{kind:"none", title:"Odd covers", rationale:"r", evidence:["PROJ-905"], covers:"empty-container", actions:[]}')
two_run "[$COVER_STR]"
assert_eq "2/jw-review.sh: proposal \"Odd covers\": covers must be a list of finding codes" "$RC/$ERR" "covers that is not a list is refused"
plan_run "[$CLOSE_READY]"
assert_jq "a key with one act finding needs no covers" "$OUT" '.proposals[0].covers == null'

# The none kind: no action, with a reason.
NONE_OK=$(prop none 'No change to 903' '["PROJ-903"]' '[]')
plan_run "[$NONE_OK,$CLOSE_READY,$LABEL_EMPTY]"
assert_eq "0" "$RC" "a none proposal with no action is accepted"
assert_jq "a none proposal sorts last" "$OUT" '[.proposals[] | .kind] == ["close", "label", "none"]'
assert_jq "and it covers the finding of its key" "$OUT" '.uncovered_act == []'
rejects "a none proposal that carries an action" \
  "[$(prop none 'None with action' '["PROJ-903"]' '[{"action":"label","issue":"PROJ-903","add":["x"],"remove":[]}]')]" \
  'proposal "None with action": a none proposal takes no actions'
plan_run "[$NONE_OK]" --format md
assert_eq "yes" "$(printf '%s\n' "$OUT" | grep -qF 'Kind: none (no action)' && echo yes || echo no)" "md shows a none proposal as no action"
two_run "[$COVER_ONE]" --format md
assert_eq "yes" "$(printf '%s\n' "$OUT" | grep -qF -- '- Covers: empty-container' && echo yes || echo no)" "md shows what a proposal covers"

align_finish
