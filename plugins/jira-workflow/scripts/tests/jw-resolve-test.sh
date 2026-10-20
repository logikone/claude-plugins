#!/usr/bin/env bash
# Unit tests for scripts/jw-resolve.sh — the bundled points-scale/points-field/
# epic_link/sprint-field resolver.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RESOLVE="$PLUGIN_DIR/jw-resolve.sh"
CACHE="$PLUGIN_DIR/jw-cache.sh"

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
  printf '%s' '{"jira_projects":["WEB"],"default_project":"WEB","points_scale":"fibonacci"}' \
    > "$WORK/.jira-workflow.json"
}

resolve() {
  local out rc
  out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$RESOLVE" "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  return $rc
}

cache() {
  CLAUDE_PROJECT_DIR="$WORK" bash "$CACHE" "$@" >/dev/null
}

# --- everything unresolved ---------------------------------------------------

new_root
out=$(resolve WEB Story); RC=$?
assert_eq "0" "$RC" "resolve exits 0 even with nothing cached yet"
assert_eq "fibonacci" "$(jq -r '.points_scale' <<<"$out")" "points_scale always resolves"
assert_eq "null" "$(jq -c '.points_field' <<<"$out")" "an unresolved points_field is a bare null"
assert_eq "null" "$(jq -c '.epic_link_field' <<<"$out")" "an unresolved epic_link_field is a bare null"
assert_eq "null" "$(jq -c '.sprint_field' <<<"$out")" "an unresolved sprint_field is a bare null"
rm -rf "$WORK"

# --- resolved fields, including a confirmed absence --------------------------

new_root
cache points-field put WEB Story '{"field_id":"customfield_10016","field_name":"Story Points","type":"number"}'
cache field put WEB Story epic_link '{"field_id":null}'
cache sprint-field put WEB '{"field_id":"customfield_10020","field_name":"Sprint"}'

out=$(resolve WEB Story); RC=$?
assert_eq "customfield_10016" "$(jq -r '.points_field.field_id' <<<"$out")" "a cached points_field comes back as an object"
assert_eq '{"field_id":null}' "$(jq -c '.epic_link_field' <<<"$out")" "a confirmed absence is an object, not a bare null"
assert_eq "customfield_10020" "$(jq -r '.sprint_field.field_id' <<<"$out")" "a cached sprint_field comes back as an object"
rm -rf "$WORK"

# --- skip flags ---------------------------------------------------------------

new_root
cache field put WEB Story epic_link '{"field_id":"customfield_10014"}'
cache sprint-field put WEB '{"field_id":"customfield_10020"}'

out=$(resolve WEB Story --no-epic --no-sprint); RC=$?
assert_eq "null" "$(jq -c '.epic_link_field' <<<"$out")" "--no-epic skips resolving epic_link_field even when cached"
assert_eq "null" "$(jq -c '.sprint_field' <<<"$out")" "--no-sprint skips resolving sprint_field even when cached"
rm -rf "$WORK"

# --- usage errors --------------------------------------------------------------

new_root
out=$(resolve WEB); RC=$?
assert_eq "2" "$RC" "missing the issue-type argument is a usage error"

out=$(resolve WEB Story --bogus); RC=$?
assert_eq "2" "$RC" "an unknown flag is a usage error"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
