#!/usr/bin/env bash
# Tests for jw-review.sh check: the rules of the hierarchy review. Each case builds a
# small input by hand, as prepare would print it, and reads the findings. The file
# grows by part: the core rules, then the section rule, then the notices, then the
# orphans, the hints, the dismissals, and the determinism.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

TODAY=2026-11-06
# The anchor is the Epic level, so no container sits below it and no-parent stays quiet.
# A case that tests no-parent sets a higher anchor for itself.
base_root() { new_root; hier '{"anchor_type":"Epic"}'; }
base_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# --- Part 5a: input, applies, and the core rules -------------------------------------

# A site with no type above the Epic level gets applies false and nothing else.
NOHIGH='[{"name":"Epic","hierarchyLevel":1},{"name":"Story","hierarchyLevel":0}]'
chk "$(jq -nc --argjson t "$NOHIGH" '{types: $t, containers: [], children: [], recent_closed: [], probe: []}')"
assert_eq "0" "$RC" "check exits 0 when the site has no type above the Epic level"
assert_jq "the report says applies false" "$OUT" '.meta.applies == false and .meta.today == "2026-11-06"'
assert_jq "the report holds nothing else" "$OUT" 'keys == ["meta"]'

# --expect compares the server count with the records held.
E1=$(rissue PROJ-4 Epic 1 indeterminate)
E2=$(rissue PROJ-5 Epic 1 indeterminate)
BASE_IN=$(chk_input "$(arr "$E1" "$E2")" '[]')
chk "$BASE_IN" --expect containers=2 --expect children=0 --expect recent_closed=0 --expect probe=0
assert_eq "0" "$RC" "check exits 0 when every count matches"
assert_jq "the report echoes the verified counts" "$OUT" '.meta.expected == {containers: 2, children: 0, recent_closed: 0, probe: 0}'
assert_jq "the report counts its input" "$OUT" '.meta.input == {containers: 2, children: 0, recent_closed: 0, probe: 0}'
chk "$BASE_IN" --expect containers=3
assert_eq "2/jw-review.sh: count mismatch: containers expected 3, held 2" "$RC/$ERR" \
  "a count that differs exits 2 and names the query"
chk "$BASE_IN" --expect containers=3 --expect children=1 --expect probe=0
assert_eq "2/jw-review.sh: count mismatch: children expected 1, held 0; containers expected 3, held 2" "$RC/$ERR" \
  "the message names every query that differs, in name order"
chk "$BASE_IN" --expect bogus=1
assert_eq "2" "$RC" "an unknown --expect name exits 2"
chk "$BASE_IN" --expect containers=x
assert_eq "2" "$RC" "an --expect count that is not a number exits 2"
chk "$BASE_IN" --expect containers=1 --expect containers=1
assert_eq "2" "$RC" "an --expect name given twice exits 2"
chk "$BASE_IN" --expect
assert_eq "2" "$RC" "--expect with no value exits 2"

# A required key that is missing, or of the wrong type, exits 2 and names the issue and the key.
NOASSIGNEE=$(rissue PROJ-4 Epic 1 indeterminate | jq -c 'del(.fields.assignee)')
chk "$(chk_input "$(arr "$NOASSIGNEE")" '[]')"
assert_eq "2/jw-review.sh: PROJ-4: missing required key assignee" "$RC/$ERR" "a container with no assignee key exits 2"
NOCREATED=$(rissue PROJ-10 Story 0 new | jq -c 'del(.fields.created)')
chk "$(chk_input "$(arr "$E1")" "$(arr "$NOCREATED")")"
assert_eq "2/jw-review.sh: PROJ-10: missing required key created" "$RC/$ERR" "a child with no created key exits 2"
NOUPD=$(rissue PROJ-11 Story 0 done | jq -c 'del(.fields.updated)')
chk "$(chk_input "$(arr "$E1")" '[]' "$(arr "$NOUPD")")"
assert_eq "2/jw-review.sh: PROJ-11: missing required key updated" "$RC/$ERR" "a recent-closed issue with no updated key exits 2"
BADLABELS=$(rissue PROJ-4 Epic 1 indeterminate '{"labels":"x"}')
chk "$(chk_input "$(arr "$BADLABELS")" '[]')"
assert_eq "2/jw-review.sh: PROJ-4: labels must be null or an array" "$RC/$ERR" "a labels value of the wrong type exits 2"
BADDATE=$(rissue PROJ-4 Epic 1 indeterminate '{"created":"yesterday"}')
chk "$(chk_input "$(arr "$BADDATE")" '[]')"
assert_eq "2/jw-review.sh: PROJ-4: created must start with a date, YYYY-MM-DD" "$RC/$ERR" "a created value that is no date exits 2"
NOSTATUS=$(rissue PROJ-10 Story 0 new "$(par PROJ-4 Epic 1 indeterminate | jq -c 'del(.parent.fields.status)')")
chk "$(chk_input "$(arr "$E1")" "$(arr "$NOSTATUS")")"
assert_eq "2/jw-review.sh: PROJ-10: parent PROJ-4 lacks required key status" "$RC/$ERR" "a nested parent with no status exits 2"
NOCAT=$(rissue PROJ-4 Epic 1 indeterminate '{"status":{"name":"Odd"}}')
chk "$(chk_input "$(arr "$NOCAT")" '[]')"
assert_eq "2/jw-review.sh: PROJ-4: status has no category" "$RC/$ERR" "a status with no category exits 2"
chk "$(chk_input "$(arr "$E1" "$E1")" '[]')"
assert_eq "2/jw-review.sh: duplicate key PROJ-4 in the input" "$RC/$ERR" "a key twice in the input exits 2"
printf '[1]' > "$T/arr.json"
review check --today "$TODAY" "$T/arr.json"
assert_eq "2" "$RC" "an input that is not one object exits 2"
printf '{"types":[]}' > "$T/short.json"
review check --today "$TODAY" "$T/short.json"
assert_eq "2/jw-review.sh: the input has no containers key" "$RC/$ERR" "an input with no containers key exits 2"

# Usage errors
review check --today 2026-02-30 "$T/chk-input.json"
assert_eq "2" "$RC" "a day that the month lacks exits 2"
review check --today yesterday "$T/chk-input.json"
assert_eq "2" "$RC" "a --today that is no date exits 2"
review check --bogus
assert_eq "2" "$RC" "an unknown flag exits 2"
review check "$T/absent.json"
assert_eq "2" "$RC" "an unreadable input file exits 2"

# ready-to-close: an open container with children, and every child closed.
READY=$(rissue PROJ-20 Epic 1 indeterminate)
CLOSED_KID=$(rissue PROJ-21 Story 0 done "$(par PROJ-20 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$READY")" '[]' '[]' "$(arr "$CLOSED_KID")")"
assert_eq "ready-to-close" "$(codes_of PROJ-20)" "an open container with only closed children is ready to close"
assert_jq "the finding names the issue, its type, and its level" "$OUT" \
  '.findings[0] | .key == "PROJ-20" and .type == "Epic" and .level == "act" and .summary == "Summary of PROJ-20"'
assert_eq "$REVIEW_DESC" "$(printf '%s' "$OUT" | jq -r '.candidates[0].description')" \
  "a ready-to-close container is a candidate with its description"
assert_jq "only the container is a candidate" "$OUT" '[.candidates[].key] == ["PROJ-20"]'

DESC=$(rissue PROJ-20 Epic 1 indeterminate '{"description":"## Purpose\nShip it."}')
chk "$(chk_input "$(arr "$DESC")" '[]' '[]' "$(arr "$CLOSED_KID")")"
assert_jq "a candidate carries the whole description" "$OUT" '.candidates[0].description == "## Purpose\nShip it."'

OPEN_KID=$(rissue PROJ-22 Story 0 new "$(par PROJ-20 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$READY")" "$(arr "$OPEN_KID")" '[]' "$(arr "$CLOSED_KID")")"
assert_eq "" "$(codes_of PROJ-20)" "one open child stops ready-to-close"

for status_json in '{"name":"Proposed","statusCategory":{"key":"new"}}' '{"name":"Blocked","statusCategory":{"key":"indeterminate"}}'; do
  KID=$(rissue PROJ-22 Story 0 new "$(par PROJ-20 Epic 1 indeterminate)" "{\"status\":$status_json}")
  chk "$(chk_input "$(arr "$READY")" "$(arr "$KID")" '[]' "$(arr "$CLOSED_KID")")"
  assert_eq "" "$(codes_of PROJ-20)" "a child in $(printf '%s' "$status_json" | jq -r .name) counts as open"
done

DECLINED=$(rissue PROJ-23 Story 0 done "$(par PROJ-20 Epic 1 indeterminate)" '{"status":{"name":"Declined","statusCategory":{"key":"done"}}}')
chk "$(chk_input "$(arr "$READY")" '[]' '[]' "$(arr "$DECLINED")")"
assert_eq "ready-to-close" "$(codes_of PROJ-20)" "a Declined child counts as closed"

chk "$(chk_input "$(arr "$READY")" '[]' "$(arr "$CLOSED_KID")" '[]')"
assert_eq "ready-to-close" "$(codes_of PROJ-20)" "a recent-closed child is a closed child as well"

# A sub-task is no child of the epic: its parent is a story.
SUBTASK=$(rissue PROJ-24 Sub-task -1 new "$(par PROJ-21 Story 0 done)")
chk "$(chk_input "$(arr "$READY")" "$(arr "$SUBTASK")" '[]' "$(arr "$CLOSED_KID")")"
assert_eq "ready-to-close" "$(codes_of PROJ-20)" "an open sub-task under a story does not block ready-to-close on the epic"

# A container with a closed child and an open child that is a container itself
SUBEPIC=$(rissue PROJ-25 Epic 1 new "$(par PROJ-26 Project 2 indeterminate)")
PROJ=$(rissue PROJ-26 Project 2 indeterminate)
chk "$(chk_input "$(arr "$PROJ" "$SUBEPIC")" '[]' '[]' '[]')"
assert_eq "" "$(codes_of PROJ-26)" "an open container under a container counts as an open child"

# empty-container
EMPTY_IP=$(rissue PROJ-30 Epic 1 indeterminate)
chk "$(chk_input "$(arr "$EMPTY_IP")" '[]')"
assert_eq "empty-container" "$(codes_of PROJ-30)" "an empty container in progress fires at any age"
assert_jq "an empty-container finding is act level and not a candidate" "$OUT" \
  '(.findings[] | select(.key == "PROJ-30") | .level) == "act" and .candidates == []'

EMPTY_14=$(rissue PROJ-31 Epic 1 new '{"created":"2026-10-23T00:00:00.000+0000"}')
EMPTY_13=$(rissue PROJ-32 Epic 1 new '{"created":"2026-10-24T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$EMPTY_14" "$EMPTY_13")" '[]')"
assert_eq "empty-container" "$(codes_of PROJ-31)" "an empty To Do container fires at empty_grace_days"
assert_eq "" "$(codes_of PROJ-32)" "an empty To Do container does not fire one day before"

hier '{"anchor_type":"Epic","review":{"empty_grace_days":30}}'
chk "$(chk_input "$(arr "$EMPTY_14")" '[]')"
assert_eq "" "$(codes_of PROJ-31)" "empty_grace_days is a setting"
base_root

NEW_READY=$(rissue PROJ-33 Epic 1 new '{"created":"2026-01-01T00:00:00.000+0000"}')
CLOSED33=$(rissue PROJ-34 Story 0 done "$(par PROJ-33 Epic 1 new)")
chk "$(chk_input "$(arr "$NEW_READY")" '[]' '[]' "$(arr "$CLOSED33")")"
assert_eq "ready-to-close" "$(codes_of PROJ-33)" "a container with only closed children is not empty"

# open-under-closed
CLOSED_EPIC_KID=$(rissue PROJ-40 Story 0 new "$(par PROJ-41 Epic 1 done)")
chk "$(chk_input "$(arr "$E1")" "$(arr "$CLOSED_EPIC_KID")")"
assert_eq "open-under-closed" "$(codes_of PROJ-40)" "an open story under a closed epic fires, and the finding names the story"
assert_jq "the detail names the closed parent" "$OUT" \
  '.findings[] | select(.code == "open-under-closed") | .detail == {parent: "PROJ-41", parent_status: "Done"}'

EXT_KID=$(rissue PROJ-42 Story 0 new "$(par OTHER-5 Project 2 done)")
chk "$(chk_input "$(arr "$E1")" "$(arr "$EXT_KID")")"
assert_eq "open-under-closed" "$(codes_of PROJ-42)" "a parent in another project is judged by its nested status"
EXT_OPEN=$(rissue PROJ-43 Story 0 new "$(par OTHER-5 Project 2 indeterminate)")
chk "$(chk_input "$(arr "$E1")" "$(arr "$EXT_OPEN")")"
assert_eq "" "$(codes_of PROJ-43)" "an open parent in another project gives no finding"

CLOSED_STORY_KID=$(rissue PROJ-44 Sub-task -1 new "$(par PROJ-45 Story 0 done)")
chk "$(chk_input "$(arr "$E1")" "$(arr "$CLOSED_STORY_KID")")"
assert_eq "" "$(codes_of PROJ-44)" "an open sub-task under a closed story is no open-under-closed case"

EPIC_UNDER_CLOSED=$(rissue PROJ-46 Epic 1 indeterminate "$(par PROJ-47 Project 2 done)")
KID46=$(rissue PROJ-49 Story 0 new "$(par PROJ-46 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$EPIC_UNDER_CLOSED")" "$(arr "$KID46")")"
assert_eq "open-under-closed" "$(codes_of PROJ-46)" "an open epic under a closed project fires"

CLOSED_ISSUE_UNDER_CLOSED=$(rissue PROJ-48 Story 0 done "$(par PROJ-41 Epic 1 done)")
chk "$(chk_input "$(arr "$E1")" "$(arr "$CLOSED_ISSUE_UNDER_CLOSED")")"
assert_eq "" "$(codes_of PROJ-48)" "a closed issue under a closed epic is fine"

# A marked catch-all never gets ready-to-close or empty-container.
CA_EMPTY=$(rissue PROJ-50 Epic 1 indeterminate '{"labels":["catch-all"]}')
CA_READY=$(rissue PROJ-51 Epic 1 indeterminate '{"labels":["catch-all"]}')
CLOSED51=$(rissue PROJ-52 Story 0 done "$(par PROJ-51 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$CA_EMPTY" "$CA_READY")" '[]' '[]' "$(arr "$CLOSED51")")"
assert_eq "" "$(codes_of PROJ-50)" "an empty catch-all is no empty-container finding"
assert_eq "" "$(codes_of PROJ-51)" "a catch-all with only closed children is no ready-to-close finding"
assert_jq "a marked catch-all is listed, with its open child count" "$OUT" \
  '.catch_alls == [{key: "PROJ-50", type: "Epic", summary: "Summary of PROJ-50", open_children: 0},
                   {key: "PROJ-51", type: "Epic", summary: "Summary of PROJ-51", open_children: 0}]'
assert_jq "a marked catch-all is a candidate with its description" "$OUT" \
  '[.candidates[].key] == ["PROJ-50", "PROJ-51"]'

# A closed container in the input is not judged.
CLOSED_CONT=$(rissue PROJ-53 Epic 1 done)
chk "$(chk_input "$(arr "$CLOSED_CONT")" '[]')"
assert_eq "" "$(codes_of PROJ-53)" "a closed container gets no finding"

# Report shape and order
chk "$(chk_input "$(arr "$READY" "$EMPTY_IP" "$EPIC_UNDER_CLOSED")" "$(arr "$KID46")" '[]' "$(arr "$CLOSED_KID")")"
assert_jq "the findings run in the order of the spec table, then by key" "$OUT" \
  '[.findings[] | "\(.code):\(.key)"] == ["ready-to-close:PROJ-20","empty-container:PROJ-30","open-under-closed:PROJ-46"]'
assert_jq "the counts hold every code, with zeros" "$OUT" \
  '.counts.by_code == {"ready-to-close":1,"empty-container":1,"open-under-closed":1,"missing-section":0,"no-parent":0,"stale":0,"long-running":0,"too-large":0,"catch-all-large":0}
   and .counts.by_type == {"Epic": 3} and .counts.dismissed == 0'
assert_jq "the project comes from the issue keys" "$OUT" '.meta.project == "PROJ"'

# --- Part 5b: missing-section --------------------------------------------------------

# ADF as the Jira editor stores it: a heading, then a paragraph.
ADF_PURPOSE='{"type":"doc","version":1,"content":[{"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"Purpose"}]},{"type":"paragraph","content":[{"type":"text","text":"Why."}]}]}'
ADF_OTHER='{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"No sections here."}]}]}'

# missing_of KEY: the detail.missing list of the missing-section finding for KEY, or "none".
missing_of() {
  printf '%s' "$OUT" | jq -r --arg k "$1" \
    '[.findings[] | select(.key == $k and .code == "missing-section") | .detail.missing] | if length == 0 then "none" else (.[0] | tojson) end'
}

NOPURPOSE=$(rissue PROJ-60 Epic 1 new '{"description":null}')
chk "$(chk_input "$(arr "$NOPURPOSE")" '[]')"
assert_eq '["purpose"]' "$(missing_of PROJ-60)" "an epic with no description lacks the purpose section"
assert_jq "a missing-section finding is act level" "$OUT" '.findings[] | select(.code == "missing-section") | .level == "act"'

HASPURPOSE=$(rissue PROJ-61 Epic 1 new '{"description":"## Purpose\nShip it."}')
chk "$(chk_input "$(arr "$HASPURPOSE")" '[]')"
assert_eq "none" "$(missing_of PROJ-61)" "an epic with a purpose section lacks nothing"

ADF_OK=$(rissue PROJ-62 Epic 1 new "$(jq -nc --argjson d "$ADF_PURPOSE" '{description: $d}')")
ADF_BAD=$(rissue PROJ-63 Epic 1 new "$(jq -nc --argjson d "$ADF_OTHER" '{description: $d}')")
chk "$(chk_input "$(arr "$ADF_OK" "$ADF_BAD")" '[]')"
assert_eq "none" "$(missing_of PROJ-62)" "an ADF description with a Purpose heading counts"
assert_eq '["purpose"]' "$(missing_of PROJ-63)" "an ADF description with no section lacks the purpose"

SHARED_LINE=$(rissue PROJ-64 Epic 1 new '{"description":"Purpose: ship the thing"}')
chk "$(chk_input "$(arr "$SHARED_LINE")" '[]')"
assert_eq '["purpose"]' "$(missing_of PROJ-64)" "a label that shares its line with text does not count"

# A Project needs purpose, in_scope, out_of_scope, and ends_when. Done when fills ends_when.
PROJ_DESC_NO_END=$'## Purpose\nP\n## Scope\nS\n## Out of scope\nO'
PROJ_NOEND=$(rissue PROJ-65 Project 2 new "$(jq -nc --arg d "$PROJ_DESC_NO_END" '{description: $d}')")
PROJ_DONEWHEN=$(rissue PROJ-66 Project 2 new "$(jq -nc --arg d "$PROJ_DESC_NO_END"$'\n## Done when\nAll closed.' '{description: $d}')")
chk "$(chk_input "$(arr "$PROJ_NOEND" "$PROJ_DONEWHEN")" '[]')"
assert_eq '["ends_when"]' "$(missing_of PROJ-65)" "a project with no end condition lacks ends_when"
assert_eq "none" "$(missing_of PROJ-66)" "a Done when heading satisfies ends_when"

# A marked catch-all uses catch_all_sections in place of the rule of its type.
PROJ_CA=$(rissue PROJ-67 Project 2 new '{"labels":["catch-all"],"description":"## Purpose\nP\n## Admission test\nA"}')
chk "$(chk_input "$(arr "$PROJ_CA")" '[]')"
assert_eq "none" "$(missing_of PROJ-67)" "a marked project needs no ends_when, because catch_all_sections replaces the rule"
CA_NOADMIT=$(rissue PROJ-68 Epic 1 new '{"labels":["catch-all"],"description":"## Purpose\nP"}')
chk "$(chk_input "$(arr "$CA_NOADMIT")" '[]')"
assert_eq '["admission_test"]' "$(missing_of PROJ-68)" "a catch-all with no admission test lacks it"

# The missing keys run in the canonical order.
hier '{"anchor_type":"Epic","required_sections":{"Epic":["decisions","purpose","kpis"]}}'
chk "$(chk_input "$(arr "$NOPURPOSE")" '[]')"
assert_eq '["purpose","kpis","decisions"]' "$(missing_of PROJ-60)" "the missing keys run in the canonical order"

hier '{"anchor_type":"Epic","required_sections":{"Epic":[]}}'
chk "$(chk_input "$(arr "$NOPURPOSE")" '[]')"
assert_eq "none" "$(missing_of PROJ-60)" "an empty required list requires nothing"

# A type with no entry of its own uses the star rule. Theme is a custom container type.
hier '{"anchor_type":"Epic","required_sections":{"*":["purpose","kpis"]}}'
THEME=$(rissue PROJ-69 Theme 2 new '{"description":"## Purpose\nP"}')
chk "$(chk_input "$(arr "$THEME")" '[]' | jq -c '.types += [{"name":"Theme","hierarchyLevel":2}]')"
assert_eq '["kpis"]' "$(missing_of PROJ-69)" "a type with no entry of its own uses the star rule"

hier '{"anchor_type":"Epic","review":{"catch_all_sections":["purpose"]}}'
chk "$(chk_input "$(arr "$CA_NOADMIT")" '[]')"
assert_eq "none" "$(missing_of PROJ-68)" "catch_all_sections is a setting"
base_root

# A closed container is not judged for sections.
CLOSED_NODESC=$(rissue PROJ-70 Epic 1 done '{"description":null}')
chk "$(chk_input "$(arr "$CLOSED_NODESC")" '[]')"
assert_eq "none" "$(missing_of PROJ-70)" "a closed container is not judged for sections"

align_finish
