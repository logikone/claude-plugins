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
assert_jq "the finding names the issue, its type, its status, and its level" "$OUT" \
  '.findings[0] | .key == "PROJ-20" and .type == "Epic" and .status == "In Progress" and .level == "act" and .summary == "Summary of PROJ-20"'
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
assert_eq "yes/no" "$(has_code PROJ-33 ready-to-close)/$(has_code PROJ-33 empty-container)" \
  "a container with only closed children is not empty"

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

# --- Part 5c: the notices -------------------------------------------------------------

# no-parent: a container below the anchor level with no parent. The anchor is Program.
hier '{"anchor_type":"Program"}'
NP_EPIC=$(rissue PROJ-80 Epic 1 new)
NP_PROJECT=$(rissue PROJ-81 Project 2 new)
NP_PROGRAM=$(rissue PROJ-82 Program 3 new)
NP_EXT=$(rissue PROJ-83 Epic 1 new "$(par OTHER-5 Program 3 indeterminate)")
NP_IN=$(rissue PROJ-84 Epic 1 new "$(par PROJ-82 Program 3 new)")
chk "$(chk_input "$(arr "$NP_EPIC" "$NP_PROJECT" "$NP_PROGRAM" "$NP_EXT" "$NP_IN")" '[]')"
assert_eq "yes" "$(has_code PROJ-80 no-parent)" "an epic with no parent fires when the anchor is above it"
assert_eq "yes" "$(has_code PROJ-81 no-parent)" "a project one level below the anchor fires"
assert_eq "no" "$(has_code PROJ-82 no-parent)" "a container at the anchor level does not fire"
assert_eq "no" "$(has_code PROJ-83 no-parent)" "a parent in another project is a parent"
assert_eq "no" "$(has_code PROJ-84 no-parent)" "an epic with a parent in the project does not fire"
assert_jq "a no-parent finding is notice level" "$OUT" '.findings[] | select(.code == "no-parent") | .level == "notice"'
hier '{}'
chk "$(chk_input "$(arr "$NP_PROGRAM")" '[]')"
assert_eq "yes" "$(has_code PROJ-82 no-parent)" "with no anchor_type, the highest type is the anchor"
NP_CA=$(rissue PROJ-85 Epic 1 new '{"labels":["catch-all"]}')
hier '{"anchor_type":"Program"}'
chk "$(chk_input "$(arr "$NP_CA")" '[]')"
assert_eq "yes" "$(has_code PROJ-85 no-parent)" "a marked catch-all still needs a parent"
base_root

# stale: an Epic or Project in progress, with no update in stale_days (90).
S90=$(rissue PROJ-90 Epic 1 indeterminate '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-08T00:00:00.000+0000"}')
S89=$(rissue PROJ-91 Epic 1 indeterminate '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-09T00:00:00.000+0000"}')
S_NEW=$(rissue PROJ-92 Epic 1 new '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-08T00:00:00.000+0000"}')
S_PROG=$(rissue PROJ-93 Program 3 indeterminate '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-08T00:00:00.000+0000"}')
S_PROJ=$(rissue PROJ-94 Project 2 indeterminate '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-08T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$S90" "$S89" "$S_NEW" "$S_PROG" "$S_PROJ")" '[]')"
assert_eq "yes" "$(has_code PROJ-90 stale)" "an epic in progress with no update in 90 days is stale"
assert_eq "no" "$(has_code PROJ-91 stale)" "89 days is not stale"
assert_eq "no" "$(has_code PROJ-92 stale)" "an epic that is not in progress is never stale"
assert_eq "no" "$(has_code PROJ-93 stale)" "a program is exempt from stale"
assert_eq "yes" "$(has_code PROJ-94 stale)" "a project in progress can be stale"
assert_jq "the stale detail gives the days and the newest update" "$OUT" \
  '.findings[] | select(.code == "stale" and .key == "PROJ-90") | .detail == {days_since_update: 90, newest_update: "2026-08-08", stale_days: 90}'

# The newest update of an open child, a recent-closed child, or a probed child counts.
RECENT='2026-11-01T00:00:00.000+0000'
OPEN_K=$(rissue PROJ-95 Story 0 new "$(par PROJ-90 Epic 1 indeterminate)" "{\"updated\":\"$RECENT\"}")
chk "$(chk_input "$(arr "$S90")" "$(arr "$OPEN_K")")"
assert_eq "no" "$(has_code PROJ-90 stale)" "a recent update of an open child prevents stale"
CLOSED_K=$(rissue PROJ-96 Story 0 done "$(par PROJ-90 Epic 1 indeterminate)" "{\"updated\":\"$RECENT\"}")
chk "$(chk_input "$(arr "$S90")" '[]' "$(arr "$CLOSED_K")")"
assert_eq "no" "$(has_code PROJ-90 stale)" "one recent close in a quiet epic prevents stale"
chk "$(chk_input "$(arr "$S90")" '[]' '[]' "$(arr "$CLOSED_K")")"
assert_eq "no" "$(has_code PROJ-90 stale)" "a recent update of a probed child prevents stale"
OLD_K=$(rissue PROJ-97 Story 0 new "$(par PROJ-90 Epic 1 indeterminate)" '{"updated":"2026-07-01T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$S90")" "$(arr "$OLD_K")")"
assert_eq "yes" "$(has_code PROJ-90 stale)" "an old child does not prevent stale"
OTHER_K=$(rissue PROJ-98 Story 0 new "$(par PROJ-91 Epic 1 indeterminate)" "{\"updated\":\"$RECENT\"}")
chk "$(chk_input "$(arr "$S90")" "$(arr "$OTHER_K")")"
assert_eq "yes" "$(has_code PROJ-90 stale)" "a child of another container does not count"

# long-running: age from created to today, at max_age_days (Epic 180, Project 365).
L180=$(rissue PROJ-100 Epic 1 new '{"created":"2026-05-10T00:00:00.000+0000"}')
L179=$(rissue PROJ-101 Epic 1 new '{"created":"2026-05-11T00:00:00.000+0000"}')
L365=$(rissue PROJ-102 Project 2 new '{"created":"2025-11-06T00:00:00.000+0000"}')
L364=$(rissue PROJ-103 Project 2 new '{"created":"2025-11-07T00:00:00.000+0000"}')
L_PROG=$(rissue PROJ-104 Program 3 new '{"created":"2020-01-01T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$L180" "$L179" "$L365" "$L364" "$L_PROG")" '[]')"
assert_eq "yes" "$(has_code PROJ-100 long-running)" "an epic of 180 days is long-running"
assert_eq "no" "$(has_code PROJ-101 long-running)" "an epic of 179 days is not"
assert_eq "yes" "$(has_code PROJ-102 long-running)" "a project of 365 days is long-running"
assert_eq "no" "$(has_code PROJ-103 long-running)" "a project of 364 days is not"
assert_eq "no" "$(has_code PROJ-104 long-running)" "a program is exempt from long-running"
assert_jq "the long-running detail gives the age and the limit" "$OUT" \
  '.findings[] | select(.code == "long-running" and .key == "PROJ-100") | .detail == {age_days: 180, max_age_days: 180}'

# too-large: more open children than max_children (Epic 20).
TL_EPIC=$(rissue PROJ-110 Epic 1 new)
chk "$(chk_input "$(arr "$TL_EPIC")" "$(kids_of PROJ-110 20 200)")"
assert_eq "no" "$(has_code PROJ-110 too-large)" "20 open children is not too large"
chk "$(chk_input "$(arr "$TL_EPIC")" "$(kids_of PROJ-110 21 200)")"
assert_eq "yes" "$(has_code PROJ-110 too-large)" "21 open children is too large"
assert_jq "the too-large detail gives the count and the limit" "$OUT" \
  '.findings[] | select(.code == "too-large") | .detail == {open_children: 21, max_children: 20}'
TL_PROG=$(rissue PROJ-111 Program 3 new)
chk "$(chk_input "$(arr "$TL_PROG")" "$(kids_of PROJ-111 100 300 Program 3)")"
assert_eq "no" "$(has_code PROJ-111 too-large)" "a program is exempt from too-large"

# An open container under a container counts as an open child.
hier '{"anchor_type":"Epic","review":{"max_children":{"Project":2}}}'
TL_PROJECT=$(rissue PROJ-112 Project 2 new)
SUB1=$(rissue PROJ-113 Epic 1 new "$(par PROJ-112 Project 2 new)")
SUB2=$(rissue PROJ-114 Epic 1 new "$(par PROJ-112 Project 2 new)")
SUB3=$(rissue PROJ-115 Epic 1 new "$(par PROJ-112 Project 2 new)")
chk "$(chk_input "$(arr "$TL_PROJECT" "$SUB1" "$SUB2")" '[]')"
assert_eq "no" "$(has_code PROJ-112 too-large)" "a project with 2 open epics is not too large at a limit of 2"
chk "$(chk_input "$(arr "$TL_PROJECT" "$SUB1" "$SUB2" "$SUB3")" '[]')"
assert_eq "yes" "$(has_code PROJ-112 too-large)" "a project with 3 open epics is too large at a limit of 2"
base_root

# A map value of 0 exempts a type.
hier '{"anchor_type":"Epic","review":{"max_children":{"Epic":0},"max_age_days":{"Epic":0}}}'
chk "$(chk_input "$(arr "$TL_EPIC" "$S90" "$L180")" "$(kids_of PROJ-110 25 200)")"
assert_eq "no/no/no" "$(has_code PROJ-110 too-large)/$(has_code PROJ-90 stale)/$(has_code PROJ-100 long-running)" \
  "a map value of 0 exempts the type from too-large, stale, and long-running"
base_root

# A marked catch-all skips the three delivery rules.
CA_OLD=$(rissue PROJ-120 Epic 1 indeterminate '{"labels":["catch-all"],"created":"2025-01-01T00:00:00.000+0000","updated":"2025-01-01T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$CA_OLD")" "$(kids_of PROJ-120 30 400)")"
assert_eq "no/no/no" "$(has_code PROJ-120 stale)/$(has_code PROJ-120 long-running)/$(has_code PROJ-120 too-large)" \
  "a marked catch-all skips stale, long-running, and too-large"

# catch-all-large: more than max_children_catch_all (40) open children.
CA_BIG=$(rissue PROJ-121 Epic 1 new '{"labels":["catch-all"]}')
chk "$(chk_input "$(arr "$CA_BIG")" "$(kids_of PROJ-121 40 500)")"
assert_eq "no" "$(has_code PROJ-121 catch-all-large)" "40 open children is not too large for a catch-all"
chk "$(chk_input "$(arr "$CA_BIG")" "$(kids_of PROJ-121 41 500)")"
assert_eq "yes" "$(has_code PROJ-121 catch-all-large)" "41 open children is too large for a catch-all"
assert_jq "the catch-all-large detail gives the count and the limit" "$OUT" \
  '.findings[] | select(.code == "catch-all-large") | .detail == {open_children: 41, max_children_catch_all: 40} and .level == "notice"'
chk "$(chk_input "$(arr "$TL_EPIC")" "$(kids_of PROJ-110 41 500)")"
assert_eq "no" "$(has_code PROJ-110 catch-all-large)" "an unmarked container never gets catch-all-large"

# --- Part 5d: orphans, hints, dismissal, determinism -------------------------------------

# orphans: every open child with no parent, minus the intake types.
O_STORY=$(rissue PROJ-10 Story 0 new '{"labels":["x"]}')
O_STORY9=$(rissue PROJ-9 Story 0 new)
O_SUPPORT=$(rissue PROJ-11 Support 0 new)
O_INCIDENT=$(rissue PROJ-12 Incident 0 new)
O_PARENTED=$(rissue PROJ-13 Story 0 new "$(par PROJ-4 Epic 1 new)")
O_EXT=$(rissue PROJ-14 Story 0 new "$(par OTHER-5 Epic 1 new)")
O_CLOSED=$(rissue PROJ-15 Story 0 done)
chk "$(chk_input "$(arr "$E1")" "$(arr "$O_STORY" "$O_STORY9" "$O_SUPPORT" "$O_INCIDENT" "$O_PARENTED" "$O_EXT" "$O_CLOSED")")"
assert_jq "orphans are the open children with no parent, minus the intake types, in natural key order" "$OUT" \
  '.orphans == [{key: "PROJ-9", summary: "Summary of PROJ-9", type: "Story", labels: []},
                {key: "PROJ-10", summary: "Summary of PROJ-10", type: "Story", labels: ["x"]}]'
hier '{"anchor_type":"Epic","intake_types":["Story"]}'
chk "$(chk_input "$(arr "$E1")" "$(arr "$O_STORY" "$O_SUPPORT")")"
assert_jq "intake_types is a setting" "$OUT" '[.orphans[].key] == ["PROJ-11"]'
base_root
chk "$(chk_input "$(arr "$E1")" '[]')"
assert_jq "a report with no orphan holds an empty list" "$OUT" '.orphans == [] and .hints == []'

# hints: an unmarked container whose summary holds a catch_all_hints word.
H1=$(rissue PROJ-20 Epic 1 new '{"summary":"Technical Debt cleanup"}')
H2=$(rissue PROJ-21 Epic 1 new '{"summary":"MISC work"}')
H3=$(rissue PROJ-22 Epic 1 new '{"summary":"Very indebted code"}')
H4=$(rissue PROJ-23 Epic 1 new '{"summary":"General improvements","labels":["catch-all"]}')
H5=$(rissue PROJ-24 Epic 1 new '{"summary":"General improvements and one-off fixes"}')
H6=$(rissue PROJ-25 Epic 1 new '{"summary":"Plain delivery"}')
chk "$(chk_input "$(arr "$H1" "$H2" "$H3" "$H4" "$H5" "$H6")" '[]')"
assert_jq "a hint word is found, whatever its case" "$OUT" \
  '.hints | map(select(.key == "PROJ-20" or .key == "PROJ-21")) | map({key, matched}) == [{key: "PROJ-20", matched: ["debt"]}, {key: "PROJ-21", matched: ["misc"]}]'
assert_jq "a hint must start a word" "$OUT" '[.hints[].key] | index("PROJ-22") == null'
assert_jq "a marked container is no hint" "$OUT" '[.hints[].key] | index("PROJ-23") == null'
assert_jq "hints list every word that matched, in the order of the setting" "$OUT" \
  '.hints[] | select(.key == "PROJ-24") | .matched == ["improvement", "general", "one-off"]'
assert_jq "a plain summary is no hint" "$OUT" '[.hints[].key] | index("PROJ-25") == null'
assert_jq "a hint holds the key, type, and summary" "$OUT" \
  '.hints[0] == {key: "PROJ-20", type: "Epic", summary: "Technical Debt cleanup", matched: ["debt"]}'
hier '{"anchor_type":"Epic","review":{"catch_all_hints":["delivery"]}}'
chk "$(chk_input "$(arr "$H1" "$H6")" '[]')"
assert_jq "catch_all_hints is a setting" "$OUT" '[.hints[].key] == ["PROJ-25"]'
hier '{"anchor_type":"Epic","review":{"catch_all_hints":["c++ (old)"]}}'
HR=$(rissue PROJ-26 Epic 1 new '{"summary":"Port the c++ (old) tools"}')
chk "$(chk_input "$(arr "$HR" "$H6")" '[]')"
assert_jq "a hint with regex characters matches as plain text" "$OUT" '[.hints[].key] == ["PROJ-26"]'
base_root

# Dismissal: the label review-ok-<code> on the issue removes that finding.
D_READY=$(rissue PROJ-30 Epic 1 indeterminate '{"labels":["review-ok-ready-to-close"]}')
D_READY2=$(rissue PROJ-31 Epic 1 indeterminate)
D_K30=$(rissue PROJ-32 Story 0 done "$(par PROJ-30 Epic 1 indeterminate)")
D_K31=$(rissue PROJ-33 Story 0 done "$(par PROJ-31 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$D_READY" "$D_READY2")" '[]' '[]' "$(arr "$D_K30" "$D_K31")")"
assert_eq "/ready-to-close" "$(codes_of PROJ-30)/$(codes_of PROJ-31)" \
  "the label removes ready-to-close on its own container only"
assert_jq "a dismissed finding is counted" "$OUT" '.counts.dismissed == 1 and .counts.by_code["ready-to-close"] == 1'
assert_jq "a dismissed container is no candidate" "$OUT" '[.candidates[].key] == ["PROJ-31"]'

D_WRONG=$(rissue PROJ-34 Epic 1 indeterminate '{"labels":["review-ok-empty-container"]}')
D_K34=$(rissue PROJ-35 Story 0 done "$(par PROJ-34 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$D_WRONG")" '[]' '[]' "$(arr "$D_K34")")"
assert_eq "ready-to-close" "$(codes_of PROJ-34)" "a label for another code changes nothing"
assert_jq "and counts nothing" "$OUT" '.counts.dismissed == 0'

D_EMPTY=$(rissue PROJ-36 Epic 1 indeterminate '{"labels":["review-ok-empty-container"]}')
chk "$(chk_input "$(arr "$D_EMPTY")" '[]')"
assert_eq "" "$(codes_of PROJ-36)" "review-ok-empty-container removes empty-container"

D_UNDER=$(rissue PROJ-37 Story 0 new "$(par PROJ-38 Epic 1 done)" '{"labels":["review-ok-open-under-closed"]}')
chk "$(chk_input "$(arr "$E1")" "$(arr "$D_UNDER")")"
assert_eq "" "$(codes_of PROJ-37)" "review-ok-open-under-closed on the open issue removes the finding"
D_UNDER_PARENT=$(rissue PROJ-39 Story 0 new "$(par PROJ-38 Epic 1 done '{"labels":["review-ok-open-under-closed"]}')")
chk "$(chk_input "$(arr "$E1")" "$(arr "$D_UNDER_PARENT")")"
assert_eq "open-under-closed" "$(codes_of PROJ-39)" "the label counts on the issue that the finding names, not on its parent"

D_SECTION=$(rissue PROJ-40 Epic 1 new '{"description":null,"labels":["review-ok-missing-section"]}')
chk "$(chk_input "$(arr "$D_SECTION")" '[]')"
assert_eq "" "$(codes_of PROJ-40)" "review-ok-missing-section removes missing-section"

hier '{"anchor_type":"Program"}'
D_NOPARENT=$(rissue PROJ-41 Epic 1 new '{"labels":["review-ok-no-parent"]}')
chk "$(chk_input "$(arr "$D_NOPARENT")" '[]')"
assert_eq "" "$(codes_of PROJ-41)" "a notice can be dismissed as well"
base_root

# A catch-all label and a dismissal label can sit together.
D_BOTH=$(rissue PROJ-42 Epic 1 new '{"description":"## Purpose\nP","labels":["catch-all","review-ok-missing-section"]}')
chk "$(chk_input "$(arr "$D_BOTH")" '[]')"
assert_eq "" "$(codes_of PROJ-42)" "the dismissal works on a marked catch-all"
assert_jq "and the catch-all stays marked" "$OUT" '[.catch_alls[].key] == ["PROJ-42"] and .counts.dismissed == 1'
D_BOTH2=$(rissue PROJ-43 Epic 1 new '{"description":"## Purpose\nP","labels":["catch-all","review-ok-stale"]}')
chk "$(chk_input "$(arr "$D_BOTH2")" '[]')"
assert_eq "missing-section" "$(codes_of PROJ-43)" "a dismissal for another code leaves the finding of a catch-all"

# Determinism: the same bytes when the input arrays run in reverse order.
MX_READY=$(rissue PROJ-700 Epic 1 indeterminate)
MX_EMPTY=$(rissue PROJ-701 Epic 1 indeterminate)
MX_UNDER=$(rissue PROJ-702 Epic 1 indeterminate "$(par PROJ-709 Project 2 done)")
MX_NODESC=$(rissue PROJ-703 Epic 1 new '{"description":null}')
MX_CA=$(rissue PROJ-704 Epic 1 new '{"labels":["catch-all"]}')
MX_HINT=$(rissue PROJ-705 Epic 1 new '{"summary":"Misc stuff"}')
MX_KID=$(rissue PROJ-711 Story 0 new "$(par PROJ-702 Epic 1 indeterminate)")
MX_ORPHAN=$(rissue PROJ-712 Story 0 new)
MX_CLOSED_700=$(rissue PROJ-710 Story 0 done "$(par PROJ-700 Epic 1 indeterminate)")
MX_CLOSED_702=$(rissue PROJ-713 Story 0 done "$(par PROJ-702 Epic 1 indeterminate)")
MIX_C=$(arr "$MX_READY" "$MX_EMPTY" "$MX_UNDER" "$MX_NODESC" "$MX_CA" "$MX_HINT")
MIX_K=$(jq -c --argjson a "$(arr "$MX_KID" "$MX_ORPHAN")" '. + $a' <<<"$(kids_of PROJ-704 41 900)")
MIX_IN=$(chk_input "$MIX_C" "$MIX_K" "$(arr "$MX_CLOSED_702")" "$(arr "$MX_CLOSED_700")")
chk "$MIX_IN"
FORWARD="$OUT"
assert_eq "0" "$RC" "a mixed input runs"
assert_jq "the mixed input gives findings of several codes" "$FORWARD" '[.findings[].code] | unique | length >= 3'
chk "$(printf '%s' "$MIX_IN" | jq -c '.containers |= reverse | .children |= reverse | .recent_closed |= reverse | .probe |= reverse')"
assert_eq "$FORWARD" "$OUT" "the report has the same bytes when the input arrays run in reverse order"
assert_eq "$(printf '%s' "$FORWARD" | jq -S -c .)" "$FORWARD" "the report is compact JSON with sorted keys"

# --- Input checks, one case for each key and each rule ---------------------------------------

# Every required key is required.
for k in status issuetype parent labels priority assignee description created updated summary; do
  REC=$(rissue PROJ-4 Epic 1 indeterminate | jq -c --arg k "$k" 'del(.fields[$k])')
  chk "$(chk_input "$(arr "$REC")" '[]')"
  assert_eq "2/jw-review.sh: PROJ-4: missing required key $k" "$RC/$ERR" "a container with no $k exits 2"
done
for k in status issuetype parent labels created updated summary; do
  REC=$(rissue PROJ-10 Story 0 new | jq -c --arg k "$k" 'del(.fields[$k])')
  chk "$(chk_input "$(arr "$E1")" "$(arr "$REC")")"
  assert_eq "2/jw-review.sh: PROJ-10: missing required key $k" "$RC/$ERR" "a child with no $k exits 2"
done
for k in parent updated; do
  REC=$(rissue PROJ-11 Story 0 done | jq -c --arg k "$k" 'del(.fields[$k])')
  chk "$(chk_input "$(arr "$E1")" '[]' "$(arr "$REC")")"
  assert_eq "2/jw-review.sh: PROJ-11: missing required key $k" "$RC/$ERR" "a recent-closed issue with no $k exits 2"
  chk "$(chk_input "$(arr "$E1")" '[]' '[]' "$(arr "$REC")")"
  assert_eq "2/jw-review.sh: PROJ-11: missing required key $k" "$RC/$ERR" "a probe issue with no $k exits 2"
done

# Every key has a type.
for pair in 'summary:5' 'labels:"x"' 'status:"Done"' 'issuetype:"Epic"' 'priority:5' 'assignee:5' 'description:5' 'created:5' 'updated:5'; do
  f="${pair%%:*}"; v="${pair#*:}"
  REC=$(rissue PROJ-4 Epic 1 indeterminate | jq -c --arg f "$f" --argjson v "$v" '.fields[$f] = $v')
  chk "$(chk_input "$(arr "$REC")" '[]')"
  case "$ERR" in
    "jw-review.sh: PROJ-4: $f must be "*) GOT=named ;;
    *) GOT="$ERR" ;;
  esac
  assert_eq "2/named" "$RC/$GOT" "a $f of the wrong type exits 2 and names the key"
done

# The shape of an entry, of its parent, and of its type
printf '%s' "$(chk_input '[1]' '[]')" > "$T/bad-entry.json"
review check --today "$TODAY" "$T/bad-entry.json"
assert_eq "2/jw-review.sh: an entry in containers is not an object" "$RC/$ERR" "an entry that is not an object exits 2"
printf '%s' "$(chk_input '[{"key":"X","fields":{}}]' '[]')" > "$T/bad-key.json"
review check --today "$TODAY" "$T/bad-key.json"
assert_eq '2/jw-review.sh: issue key "X" has no project prefix' "$RC/$ERR" "a key with no number exits 2"
printf '%s' "$(chk_input '[{"key":"PROJ-1"}]' '[]')" > "$T/no-fields.json"
review check --today "$TODAY" "$T/no-fields.json"
assert_eq "2/jw-review.sh: PROJ-1: no fields object" "$RC/$ERR" "an entry with no fields exits 2"
STR_PARENT=$(rissue PROJ-10 Story 0 new '{"parent":"PROJ-4"}')
chk "$(chk_input "$(arr "$E1")" "$(arr "$STR_PARENT")")"
assert_eq "2/jw-review.sh: PROJ-10: parent must be null or an object with a key" "$RC/$ERR" "a parent that is a bare string exits 2"
NOCAT_PARENT=$(rissue PROJ-10 Story 0 new "$(par PROJ-4 Epic 1 new | jq -c '.parent.fields.status = {"name":"Odd"}')")
chk "$(chk_input "$(arr "$E1")" "$(arr "$NOCAT_PARENT")")"
assert_eq "2/jw-review.sh: PROJ-10: parent PROJ-4 has a status with no category" "$RC/$ERR" "a nested parent status with no category exits 2"
NOTYPE=$(rissue PROJ-4 Mystery 1 new '{"issuetype":{"name":"Mystery"}}')
chk "$(chk_input "$(arr "$NOTYPE")" '[]')"
assert_eq '2/jw-review.sh: PROJ-4: no hierarchy level for type "Mystery"' "$RC/$ERR" "a type with no level exits 2"
chk "$(chk_input "$(arr "$E1")" '[]' | jq -c '.containers = {}')"
assert_eq "2/jw-review.sh: containers must be an array" "$RC/$ERR" "a list that is not an array exits 2"
chk "$(chk_input "$(arr "$E1")" '[]' | jq -c '.types = 5')"
assert_eq "2/jw-review.sh: types must be an array or an issueTypes object" "$RC/$ERR" "types of the wrong shape exit 2"
chk "$(chk_input "$(arr "$E1")" '[]' | jq -c '.types = [{"name":"Epic"}]')"
assert_eq "2/jw-review.sh: every entry in types needs a name and a hierarchyLevel" "$RC/$ERR" "a type with no level exits 2"
hier '{"anchor_type":"Nonesuch"}'
chk "$(chk_input "$(arr "$E1")" '[]')"
assert_eq '2/jw-review.sh: hierarchy.anchor_type "Nonesuch" names no issue type in types' "$RC/$ERR" "an anchor_type that names no type exits 2"
base_root

# A status can be named by its category name alone, or be named Done.
NAMEONLY=$(rissue PROJ-4 Epic 1 new '{"status":{"name":"Anything","statusCategory":{"name":"In Progress"}}}')
chk "$(chk_input "$(arr "$NAMEONLY")" '[]')"
assert_eq "empty-container" "$(codes_of PROJ-4)" "a category name stands in for a category key"
DONENAME=$(rissue PROJ-4 Epic 1 new '{"status":{"name":"Done"}}')
chk "$(chk_input "$(arr "$DONENAME")" '[]')"
assert_eq "0/" "$RC/$(codes_of PROJ-4)" "a status named Done counts as closed when it has no category object"

# --- The container index and the type levels, which plan reads ---------------------------------

IX_EPIC=$(rissue PROJ-800 Epic 1 indeterminate "$(par PROJ-802 Project 2 indeterminate)" '{"updated":"2026-11-05T10:00:00.000+0000"}')
IX_PROJECT=$(rissue PROJ-802 Project 2 indeterminate)
IX_CLOSED=$(rissue PROJ-803 Epic 1 done)
IX_K10=$(rissue PROJ-810 Story 0 new "$(par PROJ-800 Epic 1 indeterminate)")
IX_K9=$(rissue PROJ-809 Story 0 new "$(par PROJ-800 Epic 1 indeterminate)")
IX_DONE_KID=$(rissue PROJ-811 Story 0 done "$(par PROJ-800 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$IX_EPIC" "$IX_PROJECT" "$IX_CLOSED")" "$(arr "$IX_K10" "$IX_K9")" '[]' "$(arr "$IX_DONE_KID")")"
assert_jq "the report holds an index of every open container, in key order" "$OUT" \
  '.containers == [
     {key: "PROJ-800", type: "Epic", level: 1, status: "In Progress", summary: "Summary of PROJ-800", parent: "PROJ-802",
      updated: "2026-11-05T10:00:00.000+0000", open_child_keys: ["PROJ-809", "PROJ-810"]},
     {key: "PROJ-802", type: "Project", level: 2, status: "In Progress", summary: "Summary of PROJ-802", parent: null,
      updated: "2026-11-06T00:00:00.000+0000", open_child_keys: ["PROJ-800"]}]'
assert_jq "the report holds an index of every open child, in key order" "$OUT" \
  '.children == [{key: "PROJ-809", type: "Story", parent: "PROJ-800", updated: "2026-11-06T00:00:00.000+0000"},
                 {key: "PROJ-810", type: "Story", parent: "PROJ-800", updated: "2026-11-06T00:00:00.000+0000"}]'
assert_jq "the report holds the level of every type" "$OUT" \
  '.meta.levels == {"Strategic Initiative": 4, "Program": 3, "Project": 2, "Epic": 1, "Story": 0, "Bug": 0, "Discovery": 0, "Support": 0, "Incident": 0, "Sub-task": -1}'
chk "$(chk_input "$(arr "$IX_EPIC")" '[]' | jq -c '.types = {issueTypes: .types}')"
assert_eq "0" "$RC" "types in an issueTypes object work for check"
assert_jq "and give the same levels" "$OUT" '.meta.levels.Project == 2'

# A parent with no nested type counts as a container when it is among the fetched containers.
NONEST=$(rissue PROJ-812 Story 0 new "$(par PROJ-802 Project 2 done | jq -c 'del(.parent.fields.issuetype)')")
chk "$(chk_input "$(arr "$IX_PROJECT")" "$(arr "$NONEST")")"
assert_eq "no" "$(has_code PROJ-812 open-under-closed)" "an untyped parent that is a fetched container is a container, and a fetched container is open"
NONEST2=$(rissue PROJ-813 Story 0 new "$(par PROJ-899 Project 2 done | jq -c 'del(.parent.fields.issuetype)')")
chk "$(chk_input "$(arr "$IX_PROJECT")" "$(arr "$NONEST2")")"
assert_eq "no" "$(has_code PROJ-813 open-under-closed)" "an untyped parent that is not fetched cannot be judged a container"
NONEST3=$(rissue PROJ-814 Story 0 new "$(par PROJ-802 Project 2 done)")
chk "$(chk_input "$(arr "$IX_PROJECT")" "$(arr "$NONEST3")")"
assert_eq "no" "$(has_code PROJ-814 open-under-closed)" "a parent that is a fetched container is open, whatever its nested status says"

# --- Thresholds at the edge ---------------------------------------------------------------------

# A threshold of 1 still applies. Only 0 exempts.
hier '{"anchor_type":"Epic","review":{"max_age_days":{"Epic":1},"max_children":{"Epic":1},"stale_days":1}}'
T1_AGED=$(rissue PROJ-830 Epic 1 indeterminate '{"created":"2026-11-05T00:00:00.000+0000","updated":"2026-11-05T00:00:00.000+0000"}')
T1_BIG=$(rissue PROJ-831 Epic 1 new)
chk "$(chk_input "$(arr "$T1_AGED" "$T1_BIG")" "$(kids_of PROJ-831 2 840)")"
assert_eq "yes/yes/yes" "$(has_code PROJ-830 stale)/$(has_code PROJ-830 long-running)/$(has_code PROJ-831 too-large)" \
  "a limit of 1 day or 1 child still applies"
chk "$(chk_input "$(arr "$T1_BIG")" "$(kids_of PROJ-831 1 840)")"
assert_eq "no" "$(has_code PROJ-831 too-large)" "1 open child is not too large at a limit of 1"
base_root

# A catch-all limit of 0 turns catch-all-large off.
hier '{"anchor_type":"Epic","review":{"max_children_catch_all":0}}'
CA0=$(rissue PROJ-832 Epic 1 new '{"labels":["catch-all"]}')
chk "$(chk_input "$(arr "$CA0")" "$(kids_of PROJ-832 5 850)")"
assert_eq "no" "$(has_code PROJ-832 catch-all-large)" "a max_children_catch_all of 0 turns the rule off"
base_root

# --- Cases from the mutation audit ---------------------------------------------------------------

# A catch-all limit of 1 still applies.
hier '{"anchor_type":"Epic","review":{"max_children_catch_all":1}}'
CA1=$(rissue PROJ-840 Epic 1 new '{"labels":["catch-all"]}')
chk "$(chk_input "$(arr "$CA1")" "$(kids_of PROJ-840 1 860)")"
assert_eq "no" "$(has_code PROJ-840 catch-all-large)" "1 open child is not too large for a catch-all with a limit of 1"
chk "$(chk_input "$(arr "$CA1")" "$(kids_of PROJ-840 2 860)")"
assert_eq "yes" "$(has_code PROJ-840 catch-all-large)" "2 open children are too large for a catch-all with a limit of 1"
base_root

# The newest update among several children counts, not the oldest.
MX_EPIC=$(rissue PROJ-841 Epic 1 indeterminate '{"created":"2026-08-01T00:00:00.000+0000","updated":"2026-08-08T00:00:00.000+0000"}')
MX_OLD=$(rissue PROJ-842 Story 0 new "$(par PROJ-841 Epic 1 indeterminate)" '{"updated":"2026-07-01T00:00:00.000+0000"}')
MX_NEW=$(rissue PROJ-843 Story 0 new "$(par PROJ-841 Epic 1 indeterminate)" '{"updated":"2026-11-01T00:00:00.000+0000"}')
chk "$(chk_input "$(arr "$MX_EPIC")" "$(arr "$MX_OLD" "$MX_NEW")")"
assert_eq "no" "$(has_code PROJ-841 stale)" "the newest of two children counts for stale, in either order"
chk "$(chk_input "$(arr "$MX_EPIC")" "$(arr "$MX_NEW" "$MX_OLD")")"
assert_eq "no" "$(has_code PROJ-841 stale)" "the order of the children does not matter"

# The input must be one JSON value, and it must be an object.
printf '%s\n%s\n' "$(chk_input "$(arr "$E1")" '[]')" "$(chk_input '[]' '[]')" > "$T/two.json"
review check --today "$TODAY" "$T/two.json"
assert_eq "2/jw-review.sh: the input must be one JSON object" "$RC/$ERR" "two JSON values in the input exit 2"
: > "$T/none.json"
review check --today "$TODAY" "$T/none.json"
assert_eq "2/jw-review.sh: the input must be one JSON object" "$RC/$ERR" "an empty input exits 2"

# One missing key is enough to stop the run.
for k in types containers children recent_closed probe; do
  chk "$(chk_input "$(arr "$E1")" '[]' | jq -c --arg k "$k" 'del(.[$k])')"
  assert_eq "2/jw-review.sh: the input has no $k key" "$RC/$ERR" "an input with no $k key exits 2"
done

# --- A child in another project (review finding C1) ------------------------------------------------
# children is scoped to one project, so an open child in another project reaches check only
# through the probe. The probe holds every child of an empty container, with its status.

FX_EPIC=$(rissue PROJ-860 Epic 1 indeterminate)
FX_CLOSED=$(rissue OTHER-7 Story 0 done "$(par PROJ-860 Epic 1 indeterminate)")
FX_OPEN=$(rissue OTHER-8 Story 0 new "$(par PROJ-860 Epic 1 indeterminate)")
chk "$(chk_input "$(arr "$FX_EPIC")" '[]' '[]' "$(arr "$FX_CLOSED" "$FX_OPEN")")"
assert_eq "" "$(codes_of PROJ-860)" "an open child in another project stops ready-to-close"
chk "$(chk_input "$(arr "$FX_EPIC")" '[]' '[]' "$(arr "$FX_OPEN")")"
assert_eq "" "$(codes_of PROJ-860)" "an open child in another project stops empty-container"
assert_jq "the open foreign child is an open child of its container" "$OUT" \
  '.containers[0].open_child_keys == ["OTHER-8"] and (.containers[0].key == "PROJ-860")'
chk "$(chk_input "$(arr "$FX_EPIC")" '[]' '[]' "$(arr "$FX_CLOSED")")"
assert_eq "ready-to-close" "$(codes_of PROJ-860)" "a closed child in another project still makes a container ready to close"
NOSTATUS_PROBE=$(rissue OTHER-8 Story 0 new "$(par PROJ-860 Epic 1 indeterminate)" | jq -c 'del(.fields.status)')
chk "$(chk_input "$(arr "$FX_EPIC")" '[]' '[]' "$(arr "$NOSTATUS_PROBE")")"
assert_eq "2/jw-review.sh: OTHER-8: missing required key status" "$RC/$ERR" "a probe record with no status exits 2"
FX_OPEN2=$(rissue OTHER-9 Story 0 new "$(par PROJ-860 Epic 1 indeterminate)")
hier '{"anchor_type":"Epic","review":{"max_children":{"Epic":1}}}'
chk "$(chk_input "$(arr "$FX_EPIC")" '[]' '[]' "$(arr "$FX_OPEN" "$FX_OPEN2")")"
assert_eq "yes" "$(has_code PROJ-860 too-large)" "open children in another project count toward too-large"
base_root

align_finish
