#!/usr/bin/env bash
# Unit tests for scripts/jw-config.sh — the skill-facing config resolver.
# The distinction that matters here: unlike load-config.sh (hooks), this
# resolver lets the local file override project-wide settings.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JW_CONFIG="$(cd "$SCRIPT_DIR/.." && pwd)/jw-config.sh"

PASS=0
FAIL=0
RC=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# Runs jw-config.sh in a throwaway project root seeded with the given shared
# and local config. Echoes stdout; sets RC to the exit status.
run_cfg() {
  local shared="$1" local_cfg="$2"; shift 2
  local tmpdir out
  tmpdir=$(mktemp -d)
  [[ "$shared" != "-" ]] && printf '%s' "$shared" > "$tmpdir/.jira-workflow.json"
  [[ "$local_cfg" != "-" ]] && printf '%s' "$local_cfg" > "$tmpdir/.jira-workflow.local.json"
  local rc
  out=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" "$@" 2>/dev/null)
  rc=$?
  rm -rf "$tmpdir"
  printf '%s' "$out"
  # Callers capture this via `RC=$?` after the command substitution; a
  # subshell cannot set RC in the caller directly.
  return $rc
}

BOTH='{"jira_projects":["WEB","API"],"default_project":"WEB","agile_stance":"textbook","sprint_auto_add":false,"branch_excludes":["main","release/*"]}'
LOCAL='{"user_prefix":"dev","agile_stance":"pragmatic","branch_excludes":["scratch/*"]}'

# Local overrides win — the behavior that separates this from load-config.sh
out=$(run_cfg "$BOTH" "$LOCAL" get agile_stance); RC=$?
assert_eq "pragmatic" "$out" "local config overrides agile_stance for skills"

out=$(run_cfg "$BOTH" '-' get agile_stance); RC=$?
assert_eq "textbook" "$out" "shared agile_stance applies when no local file exists"

out=$(run_cfg "$BOTH" "$LOCAL" get user_prefix); RC=$?
assert_eq "dev" "$out" "user_prefix comes from the local file"

# branch_excludes is additive, not replaced — a local file adds to the project
# list rather than dropping main/release
out=$(run_cfg "$BOTH" "$LOCAL" get branch_excludes); RC=$?
assert_eq $'main\nrelease/*\nscratch/*' "$out" "branch_excludes merges additively and stays unique"

# require_epic_link defaults to true. A local file can override it, in the
# same way as agile_stance. The false cases matter most. This key lets a
# project with no epic layer stop reporting a DoR gap it cannot close. A
# boolean false must read as a value, not as an absent key. The explicit null
# check in jw_merged_config enforces that.
out=$(run_cfg "$BOTH" '-' get require_epic_link); RC=$?
assert_eq "true" "$out" "require_epic_link defaults to true when unset"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '-' get require_epic_link); RC=$?
assert_eq "false" "$out" "an explicit false is preserved, not re-defaulted to true"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '{"require_epic_link":true}' get require_epic_link); RC=$?
assert_eq "true" "$out" "a local file can re-enable the epic criterion the shared file turned off"

out=$(run_cfg '{"jira_projects":["WEB"]}' '{"require_epic_link":false}' get require_epic_link); RC=$?
assert_eq "false" "$out" "a local file can turn off the epic criterion for one developer"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '-' ); RC=$?
assert_eq "false" "$(printf '%s' "$out" | jq -r '.require_epic_link')" "the merged JSON carries require_epic_link for callers that read the whole object"

# A falsy value is a value, not an absence
out=$(run_cfg "$BOTH" '-' get sprint_auto_add); RC=$?
assert_eq "false" "$out" "sprint_auto_add: false reads as a value, not a miss"
assert_eq "0" "$RC" "reading a falsy value exits 0"

# points_scale: "none" turns the story-points DoR criterion off. It must
# survive the read intact — the checker skips the criterion only on a literal
# "none", so a value silently replaced by the "tshirt" default would put a
# permanently failing gate back on a team that does not estimate.
out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB","points_scale":"none"}' '-' get points_scale); RC=$?
assert_eq "none" "$out" "points_scale: none is preserved, not replaced by the tshirt default"
assert_eq "0" "$RC" "reading points_scale: none exits 0"

out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB"}' '-' get points_scale)
assert_eq "tshirt" "$out" "points_scale defaults to tshirt when unset"

out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB","points_scale":"tshirt"}' \
  '{"points_scale":"none"}' get points_scale)
assert_eq "none" "$out" "a local file can turn estimation off for one developer"

run_cfg "$BOTH" '-' get nosuchkey >/dev/null; RC=$?
assert_eq "1" "$RC" "an unknown key exits 1"

# Legacy single-project schema normalizes to the multi-project shape
out=$(run_cfg '{"jira_project":"MYPROJ"}' '-' get jira_projects); RC=$?
assert_eq "MYPROJ" "$out" "legacy jira_project normalizes into jira_projects"

out=$(run_cfg '{"jira_project":"MYPROJ"}' '-' get default_project); RC=$?
assert_eq "MYPROJ" "$out" "legacy jira_project becomes the default project"

out=$(run_cfg '{"jira_projects":["WEB","API"]}' '-' get default_project); RC=$?
assert_eq "WEB" "$out" "default_project falls back to the first configured project"

out=$(run_cfg '-' '-' get default_project); RC=$?
assert_eq "MYPROJ" "$out" "an absent config falls back to the MYPROJ placeholder"

# resolve-project is the guard every project-key-accepting skill needs
out=$(run_cfg "$BOTH" '-' resolve-project); RC=$?
assert_eq "WEB" "$out" "resolve-project with no argument returns default_project"

out=$(run_cfg "$BOTH" '-' resolve-project API); RC=$?
assert_eq "API" "$out" "resolve-project accepts any configured project"

run_cfg "$BOTH" '-' resolve-project BOGUS >/dev/null; RC=$?
assert_eq "2" "$RC" "resolve-project rejects a project the config does not list"

out=$(run_cfg "$BOTH" '-' key-pattern); RC=$?
assert_eq "(WEB|API)-[0-9]+" "$out" "key-pattern alternates the merged project list"

# The local file's project list must reach key-pattern; jw_key_pattern reads
# JIRA_PROJECTS, which load-config.sh populates from the shared file only.
out=$(run_cfg '{"jira_projects":["WEB"]}' '{"jira_projects":["WEB","MOBILE"]}' key-pattern); RC=$?
assert_eq "(WEB|MOBILE)-[0-9]+" "$out" "key-pattern reflects a local project-list override"

# Config resolution is anchored to the project root, not the caller's CWD
tmpdir=$(mktemp -d)
printf '%s' "$BOTH" > "$tmpdir/.jira-workflow.json"
mkdir -p "$tmpdir/deep/nested"
out=$(cd "$tmpdir/deep/nested" && CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" get default_project 2>/dev/null)
rm -rf "$tmpdir"
assert_eq "WEB" "$out" "config resolves from the project root when run in a subdirectory"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
