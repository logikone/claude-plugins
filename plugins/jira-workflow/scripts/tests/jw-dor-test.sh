#!/usr/bin/env bash
# Unit tests for scripts/jw-dor.sh — the Definition of Ready check.
#
# Two layers. The fixtures in dor-cases/ carry their own `expected` block and
# prove each criterion on realistic issues. The inline tests below prove the
# rules a fixture cannot reach: the cache path, the skips, the report
# arithmetic, and the refetch signal.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DOR="$PLUGIN_DIR/jw-dor.sh"
CACHE="$PLUGIN_DIR/jw-cache.sh"
CASES="$SCRIPT_DIR/dor-cases"

PASS=0
FAIL=0
RC=0
WORK=""

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# assert_jq <desc> <json> <jq filter>: pass when the filter is true.
assert_jq() {
  local desc="$1" json="$2" filter="$3"
  if printf '%s' "$json" | jq -e "$filter" >/dev/null 2>&1; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (filter '$filter' on: $json)"; ((FAIL++)) || true
  fi
}

new_root() {
  WORK=$(mktemp -d)
  printf '%s' '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}' \
    > "$WORK/.jira-workflow.json"
}

# cfg <json>: replace the shared config of the current root.
cfg() { printf '%s' "$1" > "$WORK/.jira-workflow.json"; }

cache() { CLAUDE_PROJECT_DIR="$WORK" bash "$CACHE" "$@" >/dev/null; }

# check [args]: the issue JSON arrives on stdin. Prints stdout, returns the rc.
check() {
  local out rc
  out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$DOR" check "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  return $rc
}

# issue [fields-json [jq-filter]]: a complete Story. The first argument is
# merged into fields. The second is a jq filter applied last, to delete keys.
issue() {
  local over="${1:-}" filter="${2:-.}"
  [ -n "$over" ] || over='{}'
  jq -nc --argjson o "$over" '{
    key: "PROJ-1",
    fields: ({
      summary: "Add thing",
      description: "## Context\nWe need the thing done properly, for good reasons.\n\n## Acceptance Criteria\n- Given a, when b, then c.",
      assignee: {accountId: "a"},
      status: {name: "Backlog"},
      issuetype: {name: "Story", hierarchyLevel: 0},
      customfield_10016: 3,
      customfield_10014: "PROJ-100"
    } + $o)
  }' | jq -c "$filter"
}

# desc_issue <description text>: the complete Story with another description.
desc_issue() {
  jq -nc --arg d "$1" '{description: $d}' | { read -r o; issue "$o"; }
}

# ac_verdict <description text>: pass | gap, for the acceptance_criteria row.
ac_verdict() {
  local out
  out=$(desc_issue "$1" | check)
  if ! printf '%s' "$out" | jq -e '.overall' >/dev/null 2>&1; then
    echo "error: no report"
  elif printf '%s' "$out" | jq -e '[.gaps[].criterion] | index("acceptance_criteria") != null' >/dev/null; then
    echo gap
  else
    echo pass
  fi
}

# --- fixtures: every `expected` block must hold -------------------------------

new_root
for f in "$CASES"/*.json; do
  id=$(jq -r '.case_id' "$f")
  out=$(jq -c '.issue' "$f" | check); RC=$?
  assert_eq "0" "$RC" "$id: exits 0"

  want=$(jq -r '.expected.overall // empty' "$f")
  if [ -n "$want" ]; then
    assert_eq "$want" "$(jq -r '.overall' <<<"$out")" "$id: overall"
  fi

  if jq -e '.expected.overall_in' "$f" >/dev/null; then
    assert_jq "$id: overall is one of the listed values" "$out" \
      ".overall as \$o | $(jq -c '.expected.overall_in' "$f") | index(\$o) != null"
  fi

  # A criterion that "passes" is evaluated, so it is in neither list.
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    assert_jq "$id: $name is evaluated and not a gap" "$out" \
      "([.gaps[].criterion] | index(\"$name\")) == null and ([.skipped_criteria[].criterion] | index(\"$name\")) == null"
  done < <(jq -r '((.expected.must_pass // []) + (.expected.must_not_have_gaps // []))[]' "$f")

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    assert_jq "$id: $name is a gap" "$out" "[.gaps[].criterion] | index(\"$name\") != null"
  done < <(jq -r '(.expected.must_have_gaps // [])[]' "$f")

  while IFS=$'\t' read -r name sev; do
    [ -n "$name" ] || continue
    assert_jq "$id: $name severity is $sev" "$out" \
      "[.gaps[] | select(.criterion == \"$name\") | .severity] == [\"$sev\"]"
  done < <(jq -r '(.expected.must_have_severity // {}) | to_entries[] | [.key, .value] | @tsv' "$f")
done
rm -rf "$WORK"

# --- the report is the contract jira-start, jira-quality, jira-work read ------

new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","agile_stance":"textbook","points_scale":"fibonacci"}'
out=$(issue '{"assignee":null}' 'del(.fields.description)' | check); RC=$?
assert_eq "0" "$RC" "a failing report still exits 0"
assert_eq "PROJ-1" "$(jq -r '.issue_key' <<<"$out")" "issue_key is the key"
assert_eq "Add thing" "$(jq -r '.summary' <<<"$out")" "summary is carried"
assert_eq "textbook" "$(jq -r '.agile_stance' <<<"$out")" "agile_stance is the resolved stance"
assert_eq "fibonacci" "$(jq -r '.resolved.points_scale' <<<"$out")" "resolved carries the scale the fix flow needs"
assert_eq "FAIL" "$(jq -r '.overall' <<<"$out")" "a FAIL gap makes overall FAIL"
assert_eq "2" "$(jq -r '.ready_count' <<<"$out")" "ready_count counts passes"
assert_eq "5" "$(jq -r '.total_criteria' <<<"$out")" "total_criteria counts evaluated criteria"
assert_eq "[]" "$(jq -c '.skipped_criteria' <<<"$out")" "nothing skipped on a plain Story"
assert_eq "description,acceptance_criteria,assignee" "$(jq -r '[.gaps[].criterion] | join(",")' <<<"$out")" "no description means no criteria either, and gaps keep the criterion order"
assert_jq "every gap carries fixable, message, and fix_hint" "$out" \
  '.gaps | all(.fixable == true and (.message | length > 0) and (.fix_hint | length > 0))'
assert_jq "dependencies is never evaluated here" "$out" \
  '([.gaps[].criterion] + [.skipped_criteria[].criterion]) | index("dependencies") == null'
rm -rf "$WORK"

# overall: PASS with no gap, WARN with only a WARN gap.
new_root
out=$(issue | check)
assert_eq "PASS" "$(jq -r '.overall' <<<"$out")" "a complete issue is PASS"
assert_eq "5" "$(jq -r '.ready_count' <<<"$out")" "all five pass"
out=$(issue '{"description":"## Acceptance Criteria\n- Given a, when b, then c."}' | check)
assert_eq "WARN" "$(jq -r '.overall' <<<"$out")" "a short description alone is WARN"
rm -rf "$WORK"

# --- description ---------------------------------------------------------------

new_root
d49="Acceptance Criteria:  $(printf 'x%.0s' $(seq 1 27))"   # 49 characters
d50="Acceptance Criteria:  $(printf 'x%.0s' $(seq 1 28))"   # 50 characters
assert_eq "49" "${#d49}" "fixture: 49 characters"
out=$(desc_issue "$d49" | check)
assert_jq "49 characters is a WARN" "$out" '[.gaps[] | select(.criterion == "description") | .severity] == ["WARN"]'
out=$(desc_issue "$d50" | check)
assert_jq "50 characters passes" "$out" '[.gaps[].criterion] | index("description") == null'
out=$(desc_issue $'  \n\t ' | check)
assert_jq "whitespace only is a FAIL" "$out" '[.gaps[] | select(.criterion == "description") | .severity] == ["FAIL"]'
rm -rf "$WORK"

# --- acceptance criteria: a label counts only as a section label ---------------

new_root
long="The retry loop needs a ceiling so one bad host cannot hold the queue."
assert_eq "pass" "$(ac_verdict "$long"$'\n\n## Acceptance Criteria\n- one')" "markdown heading"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n**Acceptance Criteria**\n- one')" "bold line"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n**Acceptance Criteria:**\n- one')" "bold line with the colon inside"
assert_eq "pass" "$(ac_verdict "$long"$'\n\nAcceptance Criteria:\n- one')" "plain line with a colon"
assert_eq "pass" "$(ac_verdict "$long"$'\n\nh2. Acceptance Criteria\n- one')" "Jira wiki heading"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n## Acceptance\n- one')" "Acceptance without Criteria"
assert_eq "pass" "$(ac_verdict "$long"$'\n\nAC:\n- one')" "AC with a colon"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n## Definition of Done\n- one')" "Definition of Done label"
assert_eq "pass" "$(ac_verdict "$long"$'\n\nDoD:\n- one')" "DoD label"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n- Given a job fails, when it retries, then it stops at 5.')" "Given/When/Then on one line, no label"
assert_eq "pass" "$(ac_verdict "$long"$'\n\n- **Given** a job fails\n- **When** it retries\n- **Then** it stops at 5')" "Given/When/Then across lines"
assert_eq "gap" "$(ac_verdict "$long"$'\n\nThe acceptance criteria are in the linked design doc.')" "a prose mention is not a label"
assert_eq "gap" "$(ac_verdict "$long"$'\n\nAC\n- one')" "AC alone on a line, with no colon, is not a label"
assert_eq "gap" "$(ac_verdict "$long"$'\n\nAC is covered by the design doc.')" "AC inside a sentence is not a label"
assert_eq "gap" "$(ac_verdict "$long"$'\n\nGiven the outage last week, we need a ceiling.')" "Given in prose, with no Then, is not criteria"
assert_eq "gap" "$(ac_verdict "$long")" "no label at all"
rm -rf "$WORK"

# --- ADF: one line per block, so a heading never fuses with the next block -----

new_root
adf_label=$(jq -nc '{description: {version:1,type:"doc",content:[
  {type:"heading",attrs:{level:2},content:[{type:"text",text:"Context"}]},
  {type:"paragraph",content:[{type:"text",text:"The export job drops rows when a batch exceeds the page size limit."}]},
  {type:"heading",attrs:{level:2},content:[{type:"text",text:"Acceptance Criteria"}]},
  {type:"paragraph",content:[{type:"text",text:"The job writes every row."}]}
]}}')
out=$(issue "$adf_label" | check)
assert_jq "ADF: a heading followed by prose still reads as a label" "$out" '[.gaps[].criterion] | index("acceptance_criteria") == null'
adf_prose=$(jq -nc '{description: {version:1,type:"doc",content:[
  {type:"heading",attrs:{level:2},content:[{type:"text",text:"Context"}]},
  {type:"paragraph",content:[{type:"text",text:"The acceptance criteria live in the linked design document, not here."}]}
]}}')
out=$(issue "$adf_prose" | check)
assert_jq "ADF: a prose mention is not a label" "$out" '[.gaps[].criterion] | index("acceptance_criteria") != null'
adf_empty=$(jq -nc '{description: {version:1,type:"doc",content:[]}}')
out=$(issue "$adf_empty" | check)
assert_jq "ADF: an empty document is an empty description" "$out" \
  '[.gaps[] | select(.criterion == "description") | .severity] == ["FAIL"]'
rm -rf "$WORK"

# --- second opinion: an AC gap on a real description can be accepted on review ---

# The label match is strict on purpose. A real description can still state
# testable criteria in a form it misses. The caller reads the text and re-runs
# with --accept, so the counts stay the script's arithmetic.
new_root
prose="The retry loop needs a ceiling so one bad host cannot hold the queue. Done when the job stops after 5 retries and logs the host."
out=$(desc_issue "$prose" | check)
assert_jq "an AC gap on a real description asks for a second opinion" "$out" \
  '[.gaps[] | select(.second_opinion == true) | .criterion] == ["acceptance_criteria"]'

out=$(desc_issue "$prose" | check --accept acceptance_criteria); RC=$?
assert_eq "0" "$RC" "--accept exits 0"
assert_eq "PASS" "$(jq -r '.overall' <<<"$out")" "--accept turns the AC gap into a pass"
assert_eq "5" "$(jq -r '.ready_count' <<<"$out")" "--accept counts the accepted criterion as ready"
assert_eq "[]" "$(jq -c '.gaps' <<<"$out")" "--accept leaves no gap"
assert_jq "--accept says so in the notes" "$out" '.notes | map(test("accepted on review")) | any'

out=$(issue '{"description":""}' | check --accept acceptance_criteria)
assert_jq "an empty description has nothing to accept" "$out" \
  '[.gaps[].criterion] | (index("acceptance_criteria") != null) and (index("description") != null)'
assert_jq "an empty description asks for no second opinion" "$out" '[.gaps[] | select(.second_opinion == true)] | length == 0'

out=$(issue | check --accept acceptance_criteria)
assert_jq "a matched label needs no acceptance, so the notes claim none" "$out" \
  '.notes | map(test("accepted on review")) | any | not'

out=$(desc_issue "$prose" | check --accept description); RC=$?
assert_eq "2" "$RC" "only acceptance_criteria can be accepted on review"
out=$(desc_issue "$prose" | check --accept); RC=$?
assert_eq "2" "$RC" "--accept needs a criterion"
rm -rf "$WORK"

# --- story points ---------------------------------------------------------------

# A cache hit names the field. A decoy in the fallback list must not rescue it.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}'
cache points-field put PROJ Story '{"field_id":"customfield_10099","field_name":"Points","type":"number"}'
cache field put PROJ Story epic_link '{"field_id":"customfield_10014"}'
out=$(issue '{"customfield_10099":5,"customfield_10016":null}' | check)
assert_jq "cache hit: the cached field is read" "$out" '[.gaps[].criterion] | index("story_points") == null'
assert_jq "cache hit: nothing to record" "$out" '(.discovered // {}) == {}'
out=$(issue '{"customfield_10099":null,"customfield_10016":3}' | check)
assert_jq "cache hit: a null cached field is a gap, whatever the fallback holds" "$out" \
  '[.gaps[] | select(.criterion == "story_points") | .severity] == ["FAIL"]'
out=$(issue '{"customfield_10099":0}' | check)
assert_jq "cache hit: zero is a gap" "$out" '[.gaps[].criterion] | index("story_points") != null'
out=$(issue '{}' | check)
assert_jq "cache hit: an absent field is not evaluable, not a gap" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[] | select(.criterion == "story_points") | .reason] | .[0] | test("absent"))'
rm -rf "$WORK"

# The V2 connector returns a custom field under fields.customFields, by label, with its id
# inside, and it omits a field that has no value. The script lifts each field to its id.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}'
cache points-field put PROJ Story '{"field_id":"customfield_10099","field_name":"Points","type":"number"}'
cache field put PROJ Story epic_link '{"field_id":"customfield_10014"}'
out=$(issue '{}' '.fields |= (del(.customfield_10016, .customfield_10014) | .customFields = {"Points": {"id": "customfield_10099", "value": 5}, "Epic Link": {"id": "customfield_10014", "value": "PROJ-100"}})' | check)
assert_jq "V2: a custom field under customFields is read by its id" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.gaps[].criterion] | index("epic_link")) == null and ([.skipped_criteria[].criterion] | index("story_points")) == null'
out=$(issue '{}' '.fields |= (del(.customfield_10016, .customfield_10014) | .customFields = {"Points": {"id": "customfield_10099", "value": null}})' | check --omitted-is-unset)
assert_jq "V2: a null value under customFields is a gap" "$out" \
  '[.gaps[] | select(.criterion == "story_points") | .severity] == ["FAIL"]'
out=$(issue '{}' '.fields |= del(.customfield_10016, .customfield_10014)' | check --omitted-is-unset)
assert_jq "V2: with --omitted-is-unset a points field that the issue lacks is a gap, not a skip" "$out" \
  '[.gaps[] | select(.criterion == "story_points") | .message] == ["Story points are not set"] and ([.skipped_criteria[].criterion] | index("story_points")) == null'
assert_jq "V2: with --omitted-is-unset an epic link field that the issue lacks is a gap" "$out" \
  '[.gaps[] | select(.criterion == "epic_link") | .message] == ["No epic link is set"]'
out=$(issue '{}' '.fields |= del(.customfield_10016, .customfield_10014)' | check)
assert_jq "V2: without the flag a field that the issue lacks stays not evaluable" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[] | select(.criterion == "story_points") | .reason] | .[0] | test("absent"))'
rm -rf "$WORK"

# A recorded absence stays a skip with the flag: the project has no such field.
new_root
cache points-field put PROJ Story '{"field_id":null}'
out=$(issue '{}' '.fields |= del(.customfield_10016)' | check --omitted-is-unset)
assert_jq "--omitted-is-unset does not make a gap of a recorded absence" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[].criterion] | index("story_points") != null)'
rm -rf "$WORK"

# A recorded absence is an answer.
new_root
cache points-field put PROJ Story '{"field_id":null}'
out=$(issue | check)
assert_jq "a cached null field_id skips the criterion" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[].criterion] | index("story_points") != null)'
rm -rf "$WORK"

# Scale and field type must agree. No conversion.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"tshirt"}'
cache points-field put PROJ Story '{"field_id":"customfield_10099","field_name":"Points","type":"number"}'
out=$(issue '{"customfield_10099":5}' | check)
assert_jq "tshirt scale with a numeric field is not evaluable" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[] | select(.criterion == "story_points") | .reason] | .[0] | (test("tshirt") and test("numeric")))'
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}'
cache points-field put PROJ Story '{"field_id":"customfield_10099","field_name":"Size","type":"option"}'
out=$(issue '{"customfield_10099":{"id":"1","value":"M"}}' | check)
assert_jq "a numeric scale with an option field is not evaluable" "$out" \
  '[.skipped_criteria[] | select(.criterion == "story_points")] | length == 1'
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"tshirt"}'
out=$(issue '{"customfield_10099":{"id":"1","value":"M"}}' | check)
assert_jq "tshirt with an option field reads the option" "$out" '[.gaps[].criterion] | index("story_points") == null'
rm -rf "$WORK"

# points_scale none turns the criterion off.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"none"}'
out=$(issue '{"customfield_10016":null}' | check)
assert_jq "points_scale none: not a gap" "$out" '[.gaps[].criterion] | index("story_points") == null'
assert_jq "points_scale none: one skip, naming the scale" "$out" \
  '[.skipped_criteria[] | select(.criterion == "story_points") | .reason | test("points_scale")] == [true]'
assert_eq "4" "$(jq -r '.total_criteria' <<<"$out")" "points_scale none: the denominator drops to 4"
rm -rf "$WORK"

# A per-type scale overrides the project scale.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci","issue_types":{"Bug":{"points_scale":"none"}}}'
out=$(issue '{"issuetype":{"name":"Bug","hierarchyLevel":0},"customfield_10016":null}' | check)
assert_jq "a per-type scale of none skips points for that type" "$out" \
  '[.skipped_criteria[].criterion] | index("story_points") != null'
out=$(issue '{"customfield_10016":null}' | check)
assert_jq "other types still evaluate points" "$out" '[.gaps[].criterion] | index("story_points") != null'
rm -rf "$WORK"

# The same issue must get the same answer before and after the cache learns the
# field. The default scale is tshirt, and a numeric field is the common setup.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ"}'
cache field put PROJ Story epic_link '{"field_id":"customfield_10014"}'
first=$(issue '{"customfield_10016":3}' | check)
assert_jq "scan: a numeric field under a tshirt scale is not evaluable" "$first" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.skipped_criteria[] | select(.criterion == "story_points") | .reason | test("tshirt") and test("numeric")] == [true])'
assert_eq "customfield_10016" "$(jq -r '.discovered.points.field_id' <<<"$first")" "scan: the field is still reported for the cache"
cache points-field put PROJ Story "$(jq -c '.discovered.points' <<<"$first")"
second=$(issue '{"customfield_10016":3}' | check)
assert_eq "$(jq -c '[.skipped_criteria, .gaps, .overall]' <<<"$first")" "$(jq -c '[.skipped_criteria, .gaps, .overall]' <<<"$second")" \
  "tshirt: run one and run two give the same verdict"

cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}'
rm -f "$WORK/.jira-workflow.cache.json"
cache field put PROJ Story epic_link '{"field_id":"customfield_10014"}'
first=$(issue '{"customfield_10016":3}' | check)
cache points-field put PROJ Story "$(jq -c '.discovered.points' <<<"$first")"
second=$(issue '{"customfield_10016":3}' | check)
assert_eq "PASS" "$(jq -r '.overall' <<<"$first")" "fibonacci: run one passes"
assert_eq "$(jq -c '[.skipped_criteria, .gaps, .overall]' <<<"$first")" "$(jq -c '[.skipped_criteria, .gaps, .overall]' <<<"$second")" \
  "fibonacci: run one and run two give the same verdict"
rm -rf "$WORK"

# An option value found by the scan reads as points under tshirt. The cache holds
# no option list for it, so the check records nothing and points at jira-setup.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"tshirt"}'
out=$(issue '{"customfield_10016":{"id":"1","value":"M"}}' | check)
assert_jq "scan: an option value passes under tshirt" "$out" '[.gaps[].criterion] | index("story_points") == null'
assert_jq "scan: an option field is not reported for the cache" "$out" '(.discovered // {}).points == null'
assert_jq "scan: an option field points at jira-setup" "$out" '.notes | map(test("jira-setup")) | any'
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"fibonacci"}'
out=$(issue '{"customfield_10016":{"id":"1","value":"M"}}' | check)
assert_jq "scan: an option value under a numeric scale is not evaluable" "$out" \
  '[.skipped_criteria[] | select(.criterion == "story_points") | .reason | test("option")] == [true]'
rm -rf "$WORK"

# --- epic link ------------------------------------------------------------------

new_root
cache field put PROJ Story epic_link '{"field_id":"parent"}'
out=$(issue '{"parent":{"key":"PROJ-100"},"customfield_10014":null}' | check)
assert_jq "cache hit on parent: a parent counts" "$out" '[.gaps[].criterion] | index("epic_link") == null'
out=$(issue '{"parent":null,"customfield_10014":"PROJ-100"}' | check)
assert_jq "cache hit on parent: a null parent is a gap, whatever the fallback holds" "$out" \
  '[.gaps[] | select(.criterion == "epic_link") | .severity] == ["FAIL"]'
rm -rf "$WORK"

new_root
cache field put PROJ Story epic_link '{"field_id":null}'
out=$(issue | check)
assert_jq "a cached null epic field is not evaluable" "$out" \
  '([.gaps[].criterion] | index("epic_link")) == null and ([.skipped_criteria[] | select(.criterion == "epic_link") | .reason | test("no field")] == [true])'
rm -rf "$WORK"

new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","require_epic_link":false}'
out=$(issue '{"customfield_10014":null}' | check)
assert_jq "require_epic_link false: not a gap" "$out" '[.gaps[].criterion] | index("epic_link") == null'
assert_jq "require_epic_link false: one skip" "$out" '[.skipped_criteria[] | select(.criterion == "epic_link")] | length == 1'
rm -rf "$WORK"

# A per-project override beats the flat key.
new_root
cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","require_epic_link":true,"projects":{"PROJ":{"require_epic_link":false}}}'
out=$(issue '{"customfield_10014":null}' | check)
assert_jq "the per-project require_epic_link wins" "$out" '[.skipped_criteria[].criterion] | index("epic_link") != null'
rm -rf "$WORK"

# --- epic-tier issues -----------------------------------------------------------

new_root
out=$(issue '{"issuetype":{"name":"Epic","hierarchyLevel":1},"customfield_10016":null,"customfield_10014":null}' | check)
assert_jq "epic-tier: points and epic link are skipped, not gaps" "$out" \
  '([.gaps[].criterion] | index("story_points")) == null and ([.gaps[].criterion] | index("epic_link")) == null'
assert_jq "epic-tier: both skips say so" "$out" \
  '[.skipped_criteria[] | .reason | test("epic-tier")] == [true, true]'
assert_eq "3" "$(jq -r '.total_criteria' <<<"$out")" "epic-tier: the denominator is 3"
assert_eq "PASS" "$(jq -r '.overall' <<<"$out")" "epic-tier: a complete epic is PASS"

out=$(issue '{"issuetype":{"name":"Initiative","hierarchyLevel":2},"customfield_10016":null}' | check)
assert_jq "epic-tier follows hierarchyLevel, not the type name" "$out" \
  '[.skipped_criteria[].criterion] | (index("story_points") != null)'

out=$(issue '{"issuetype":{"name":"Epic"},"customfield_10016":null}' | check)
assert_jq "epic-tier falls back to the name when hierarchyLevel is absent" "$out" \
  '[.skipped_criteria[].criterion] | (index("story_points") != null)'

out=$(issue '{"issuetype":{"name":"Epic","hierarchyLevel":0},"customfield_10016":null}' | check)
assert_jq "hierarchyLevel wins over the name when both are present" "$out" \
  '[.gaps[].criterion] | index("story_points") != null'

cfg '{"jira_projects":["PROJ"],"default_project":"PROJ","points_scale":"none"}'
out=$(issue '{"issuetype":{"name":"Epic","hierarchyLevel":1}}' | check)
assert_jq "two reasons to skip points give one skip, the structural one" "$out" \
  '[.skipped_criteria[] | select(.criterion == "story_points") | .reason | test("epic-tier")] == [true]'
rm -rf "$WORK"

# --- cache miss, refetch signal, and discovery ----------------------------------

# Cold cache and no candidate field on the issue: the caller did not fetch them.
new_root
bare=$(issue '{}' 'del(.fields.customfield_10016) | del(.fields.customfield_10014)')
out=$(printf '%s' "$bare" | check); RC=$?
assert_eq "3" "$RC" "cache miss with no candidate field exits 3"
assert_jq "the partial report says to refetch" "$out" '.needs_full_fetch == true'
assert_jq "a partial report carries no verdict" "$out" '.overall == null'

out=$(printf '%s' "$bare" | check --fetched all); RC=$?
assert_eq "0" "$RC" "--fetched all never asks for another fetch"
assert_jq "points: no known field on a full fetch is not evaluable" "$out" \
  '[.skipped_criteria[] | select(.criterion == "story_points") | .reason | test("jira-setup")] == [true]'
assert_jq "epic link: nothing found on a full fetch is a gap" "$out" \
  '[.gaps[] | select(.criterion == "epic_link") | .severity] == ["FAIL"]'
rm -rf "$WORK"

# Warm cache and a field absent from the object: not evaluable, no refetch.
new_root
cache points-field put PROJ Story '{"field_id":"customfield_10099","field_name":"P","type":"number"}'
cache field put PROJ Story epic_link '{"field_id":"parent"}'
out=$(printf '%s' "$bare" | check); RC=$?
assert_eq "0" "$RC" "a cache hit never asks for another fetch"
rm -rf "$WORK"

# A fallback find is reported so the caller can record it.
new_root
out=$(issue '{"customfield_10016":null,"customfield_10028":5,"customfield_10014":null,"parent":{"key":"PROJ-100"}}' | check)
assert_eq "customfield_10028" "$(jq -r '.discovered.points.field_id' <<<"$out")" "discovered: the points field"
assert_eq "number" "$(jq -r '.discovered.points.type' <<<"$out")" "discovered: a numeric points field"
assert_eq "parent" "$(jq -r '.discovered.epic_link.field_id' <<<"$out")" "discovered: the epic link field"
out=$(issue '{"customfield_10016":null,"customfield_10028":null}' | check)
assert_jq "a scan that finds nothing discovers nothing" "$out" '(.discovered // {}).points == null'
rm -rf "$WORK"

# The check never writes the cache. The caller records what it reports.
new_root
out=$(issue '{"customfield_10016":null,"customfield_10028":5}' | check)
assert_jq "fixture: the check ran and found a field to record" "$out" '.discovered.points.field_id == "customfield_10028"'
assert_eq "no" "$([ -e "$WORK/.jira-workflow.cache.json" ] && echo yes || echo no)" "check leaves the cache alone"
rm -rf "$WORK"

# --- already Done ----------------------------------------------------------------

new_root
out=$(issue '{"status":{"name":"Done"}}' | check)
assert_eq "PASS" "$(jq -r '.overall' <<<"$out")" "a Done issue is still evaluated"
assert_jq "a Done issue gets a note" "$out" '.notes | map(test("Done")) | any'
rm -rf "$WORK"

# --- input and errors -------------------------------------------------------------

new_root
printf '%s' "$(issue)" > "$WORK/issue.json"
out=$(check "$WORK/issue.json"); RC=$?
assert_eq "0" "$RC" "a file argument works"
assert_eq "PASS" "$(jq -r '.overall' <<<"$out")" "a file argument reads the issue"

# The Atlassian tool wraps the issue as {issues:{nodes:[issue]}}. A caller that
# pipes the response through unchanged gets the same report.
wrapped=$(issue | jq -c '{issues: {nodes: [.]}}')
out=$(printf '%s' "$wrapped" | check); RC=$?
assert_eq "0" "$RC" "a wrapped getJiraIssue response is accepted"
assert_eq "PROJ-1" "$(jq -r '.issue_key' <<<"$out")" "a wrapped response reads the first node"
out=$(printf '%s' '{"issues":{"nodes":[]}}' | check); RC=$?
assert_eq "2" "$RC" "a wrapped response with no node is a usage error"

out=$(printf '%s' 'not json' | check); RC=$?
assert_eq "2" "$RC" "invalid JSON is a usage error"
out=$(printf '%s' '{"key":"PROJ-1"}' | check); RC=$?
assert_eq "2" "$RC" "an issue with no fields object is a usage error"
out=$(issue '{}' 'del(.fields.issuetype)' | check); RC=$?
assert_eq "2" "$RC" "an issue with no issuetype is a usage error"
out=$(issue '{}' '.key = "nokey"' | check); RC=$?
assert_eq "2" "$RC" "a key with no project prefix is a usage error"
out=$(issue | check --fetched some); RC=$?
assert_eq "2" "$RC" "--fetched takes only all"
out=$(issue | check --bogus); RC=$?
assert_eq "2" "$RC" "an unknown flag is a usage error"
out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$DOR" bogus 2>/dev/null </dev/null); RC=$?
assert_eq "2" "$RC" "an unknown subcommand is a usage error"
rm -rf "$WORK"

# A config the skills cannot read stops the check: a report under the wrong
# stance would pass a gate the team set.
new_root
printf '%s' '[1]' > "$WORK/.jira-workflow.json"
out=$(issue | check); RC=$?
assert_eq "2" "$RC" "a bad config exits 2"
assert_eq "" "$out" "a bad config prints no report"
rm -rf "$WORK"

# --- fields: what to name in the fetch ----------------------------------------------

new_root
out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$DOR" fields PROJ 2>/dev/null); RC=$?
assert_eq "0" "$RC" "fields exits 0 on a cold cache"
assert_eq '["*all"]' "$out" "a cold cache asks for every field"

cache points-field put PROJ Story '{"field_id":"customfield_10016","field_name":"P","type":"number"}'
cache field put PROJ Story epic_link '{"field_id":"parent"}'
cache field put PROJ Bug epic_link '{"field_id":null}'
cache sprint-field put PROJ '{"field_id":"customfield_10020","field_name":"Sprint"}'
out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$DOR" fields PROJ 2>/dev/null)
assert_jq "a warm cache names the built-ins" "$out" \
  '(["summary","description","status","issuetype","assignee"] - .) == []'
assert_jq "a warm cache names parent once, though it is also cached" "$out" '[.[] | select(. == "parent")] | length == 1'
assert_jq "a warm cache names every cached id" "$out" \
  '(["customfield_10016","customfield_10020"] - .) == []'
assert_jq "a warm cache never asks for every field" "$out" 'index("*all") == null'
out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$DOR" fields 2>/dev/null </dev/null); RC=$?
assert_eq "2" "$RC" "fields needs a project"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
