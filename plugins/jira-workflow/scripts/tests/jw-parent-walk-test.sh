#!/usr/bin/env bash
# Unit tests for scripts/jw-parent-walk.sh — the bundled Step 3.5 cache walk.
# The invariant that matters most: parent_cached reflects the parent's cache
# state BEFORE this call's own set-child-status write, since that write
# upserts a missing record and would otherwise mask a genuine miss.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WALK="$PLUGIN_DIR/jw-parent-walk.sh"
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
}

walk() {
  local out rc
  out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$WALK" "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  return $rc
}

cache() {
  CLAUDE_PROJECT_DIR="$WORK" bash "$CACHE" "$@" >/dev/null
}

# --- --no-walk records status and stops -------------------------------------

new_root
out=$(walk PROJ-1 Done --no-walk); RC=$?
assert_eq "0" "$RC" "--no-walk exits 0"
assert_eq '{"walked":false}' "$(jq -c . <<<"$out")" "--no-walk reports walked:false"
status=$(CLAUDE_PROJECT_DIR="$WORK" bash "$CACHE" issue get PROJ-1 | jq -r '.status')
assert_eq "Done" "$status" "--no-walk still records the issue's own status"
rm -rf "$WORK"

# --- no cached record at all: parent lookup needed ---------------------------

new_root
out=$(walk PROJ-1 Done); RC=$?
assert_eq "0" "$RC" "an unresolved parent still exits 0"
assert_eq "parent-lookup" "$(jq -r '.need' <<<"$out")" "no cache record yet asks for a parent lookup"
assert_eq "PROJ-1" "$(jq -r '.key' <<<"$out")" "the lookup request names the child key"
rm -rf "$WORK"

# --- a record with no parent key also asks for a lookup ----------------------

new_root
cache issue put PROJ-1 '{"status":"In Progress"}'
out=$(walk PROJ-1 Done)
assert_eq "parent-lookup" "$(jq -r '.need' <<<"$out")" "a cached record missing the parent key still asks for a lookup"
rm -rf "$WORK"

# --- a confirmed root issue stops the walk ------------------------------------

new_root
cache issue set-parent PROJ-1 null
out=$(walk PROJ-1 Done)
assert_eq "true" "$(jq -r '.resolved' <<<"$out")" "a confirmed-root issue resolves"
assert_eq "null" "$(jq -c '.parent' <<<"$out")" "a confirmed-root issue reports parent: null"
rm -rf "$WORK"

# --- parent not yet cached: parent_cached is false even after this write ----

new_root
cache issue set-parent PROJ-1 EPIC-1
out=$(walk PROJ-1 Done)
assert_eq "EPIC-1" "$(jq -r '.parent' <<<"$out")" "the parent key comes back"
assert_eq "false" "$(jq -r '.parent_cached' <<<"$out")" "an uncached parent reports parent_cached:false"
assert_eq "true" "$(jq -r '.all_known_done' <<<"$out")" "the one known child (this issue) reads Done"
assert_eq "Done" "$(jq -r '.children["PROJ-1"]' <<<"$out")" "the child map records this issue's new status"
rm -rf "$WORK"

# --- parent already cached, sibling incomplete -------------------------------

new_root
cache issue set-parent PROJ-1 EPIC-1
cache issue set-child-status EPIC-1 PROJ-2 "In Progress"
out=$(walk PROJ-1 Done)
assert_eq "true" "$(jq -r '.parent_cached' <<<"$out")" "a parent with an existing record reports parent_cached:true"
assert_eq "false" "$(jq -r '.all_known_done' <<<"$out")" "an incomplete sibling keeps all_known_done false"
rm -rf "$WORK"

# --- parent already cached, every known child done ---------------------------

new_root
cache issue set-parent PROJ-1 EPIC-1
cache issue set-child-status EPIC-1 PROJ-2 Done
out=$(walk PROJ-1 Done)
assert_eq "true" "$(jq -r '.parent_cached' <<<"$out")" "parent_cached is true"
assert_eq "true" "$(jq -r '.all_known_done' <<<"$out")" "every known child (including this one) reads Done"
rm -rf "$WORK"

# --- re-running after set-parent is safe -------------------------------------

new_root
out=$(walk PROJ-1 Done)
assert_eq "parent-lookup" "$(jq -r '.need' <<<"$out")" "first call asks for a lookup"
cache issue set-parent PROJ-1 EPIC-1
out=$(walk PROJ-1 Done)
assert_eq "EPIC-1" "$(jq -r '.parent' <<<"$out")" "re-running after set-parent picks up the resolved parent"
status=$(CLAUDE_PROJECT_DIR="$WORK" bash "$CACHE" issue get PROJ-1 | jq -r '.status')
assert_eq "Done" "$status" "re-running set-status again does not corrupt the record"
rm -rf "$WORK"

# --- usage errors --------------------------------------------------------------

new_root
out=$(walk PROJ-1); RC=$?
assert_eq "2" "$RC" "missing the status argument is a usage error"

out=$(walk PROJ-1 Done --bogus); RC=$?
assert_eq "2" "$RC" "an unknown flag is a usage error"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
