#!/usr/bin/env bash
# Unit tests for scripts/jw-cache.sh — the .jira-workflow.cache.json helper.
# The invariants that matter: get never writes, put never clobbers siblings,
# and a miss is exit 1 with empty stdout so callers fall back to live Jira.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JW_CACHE="$(cd "$SCRIPT_DIR/.." && pwd)/jw-cache.sh"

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

new_root() {
  WORK=$(mktemp -d)
}

# Runs jw-cache.sh against the current throwaway root. Sets RC.
cache() {
  local out rc
  out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$JW_CACHE" "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  # Callers capture this via `RC=$?` after the command substitution.
  return $rc
}

# --- misses -----------------------------------------------------------------

new_root
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "1" "$RC" "transition get exits 1 when the cache file does not exist"
assert_eq "" "$out" "a miss prints nothing so callers can test for empty"
# if/else, not A && B || C: ((PASS++)) evaluates to 0 the first time and would
# fall through to the C branch.
if [[ -f "$WORK/.jira-workflow.cache.json" ]]; then
  echo "FAIL: get created the cache file"; ((FAIL++)) || true
else
  echo "PASS: get does not create the cache file"; ((PASS++)) || true
fi

# A corrupt cache degrades to a miss rather than failing the caller
printf 'not json' > "$WORK/.jira-workflow.cache.json"
cache transition get WEB Story Backlog "In Progress" >/dev/null; RC=$?
assert_eq "1" "$RC" "a corrupt cache file reads as a miss"
rm -rf "$WORK"

# --- writes -----------------------------------------------------------------

new_root
cache transition put WEB Story Backlog "In Progress" 31 >/dev/null; RC=$?
assert_eq "0" "$RC" "transition put succeeds against a missing cache file"

out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "transition get returns the id just written"

# The bug this whole script exists to prevent: a second write dropping the first
cache transition put API Bug "In Progress" Done 41 >/dev/null; RC=$?
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "a put for another project preserves the existing entry"
out=$(cache transition get API Bug "In Progress" Done); RC=$?
assert_eq "41" "$out" "the second project's entry is readable too"

# Nesting must be project → type → from → to, matching every skill's lookup
out=$(jq -r '.transitions.WEB.Story.Backlog["In Progress"]' "$WORK/.jira-workflow.cache.json")
assert_eq "31" "$out" "transitions nest as project/type/from/to"

# points_field and cloud_id share the file without disturbing transitions
cache points-field put WEB Story '{"field_id":"customfield_10016","field_name":"Story Points","type":"number"}' >/dev/null; RC=$?
cache cloud-id put abc123 >/dev/null; RC=$?
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "writing other cache sections preserves transitions"

out=$(cache points-field get WEB Story | jq -r '.field_id')
assert_eq "customfield_10016" "$out" "points-field get returns the stored field object"

out=$(cache cloud-id get); RC=$?
assert_eq "abc123" "$out" "cloud-id round-trips"

out=$(cache points-field get API Task); RC=$?
assert_eq "1" "$RC" "points-field get exits 1 for an uncached issue type"

# sprint-field is keyed by project alone — Jira scopes the sprint field to a
# board, not to an issue type. These cases pin that shape, because a skill
# that guessed a second level would miss forever against a correct write.
cache sprint-field put WEB '{"field_id":"customfield_10020","field_name":"Sprint"}' >/dev/null; RC=$?
assert_eq "0" "$RC" "sprint-field put accepts a project-keyed field object"

out=$(cache sprint-field get WEB | jq -r '.field_id')
assert_eq "customfield_10020" "$out" "sprint-field get returns the stored field object"

out=$(jq -r '.sprint_field.WEB.field_name' "$WORK/.jira-workflow.cache.json")
assert_eq "Sprint" "$out" "sprint_field nests by project only, with no issue-type level"

out=$(cache sprint-field get API); RC=$?
assert_eq "1" "$RC" "sprint-field get exits 1 for an uncached project"

out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "a sprint-field write preserves the transitions section"

out=$(cache sprint-field put WEB 'customfield_10020' 2>/dev/null); RC=$?
assert_eq "2" "$RC" "sprint-field put rejects a bare string instead of writing it"

out=$(cache sprint-field get WEB extra 2>/dev/null); RC=$?
assert_eq "2" "$RC" "sprint-field get rejects an issue-type argument it does not take"

# cached_at is refreshed on write so staleness is auditable
before=$(jq -r '.cached_at' "$WORK/.jira-workflow.cache.json")
sleep 1
cache transition put WEB Story "In Progress" Done 51 >/dev/null; RC=$?
after=$(jq -r '.cached_at' "$WORK/.jira-workflow.cache.json")
if [[ "$before" != "$after" ]]; then
  echo "PASS: put refreshes cached_at"; ((PASS++)) || true
else
  echo "FAIL: put refreshes cached_at (unchanged: $before)"; ((FAIL++)) || true
fi

# Written JSON stays valid and leaves no mktemp debris behind
if jq -e '.' "$WORK/.jira-workflow.cache.json" >/dev/null 2>&1; then
  echo "PASS: the written cache is valid JSON"; ((PASS++)) || true
else
  echo "FAIL: the written cache is valid JSON"; ((FAIL++)) || true
fi

leftovers=$(find "$WORK" -name '.jira-workflow.cache.json.*' | wc -l | tr -d ' ')
assert_eq "0" "$leftovers" "the atomic write leaves no temp files behind"

# --- usage errors -----------------------------------------------------------

cache points-field put WEB Task 'notjson' >/dev/null; RC=$?
assert_eq "2" "$RC" "points-field put rejects a non-JSON value"

cache transition get WEB Story >/dev/null; RC=$?
assert_eq "2" "$RC" "a wrong argument count is a usage error, not a miss"

cache bogus-section get >/dev/null; RC=$?
assert_eq "2" "$RC" "an unknown section is a usage error"

rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
