#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

run_in_config() {
  local json="$1" cmd="$2"
  local tmpdir
  tmpdir=$(mktemp -d)
  printf '%s' "$json" > "$tmpdir/.jira-workflow.json"
  (
    cd "$tmpdir" || exit 1
    CLAUDE_PROJECT_DIR="$tmpdir" bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      $cmd
    "
  )
  rm -rf "$tmpdir"
}

# jw_key_pattern builds the right alternation for multiple projects
out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' 'jw_key_pattern')
assert_eq "(WEB|API)-[0-9]+" "$out" "jw_key_pattern alternates all configured projects"

# The pattern matches an issue key from any configured project
out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' \
  'echo "feature/API-42-fix-thing" | grep -oE "$(jw_key_pattern)"')
assert_eq "API-42" "$out" "key pattern matches a non-default project's issue key in a branch name"

out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' \
  'echo "feature/WEB-7-fix-thing" | grep -oE "$(jw_key_pattern)"')
assert_eq "WEB-7" "$out" "key pattern matches the default project's issue key in a branch name"

# Legacy single-project config still works
out=$(run_in_config '{"jira_project": "MYPROJ"}' \
  'echo "MYPROJ-99-fix" | grep -oE "$(jw_key_pattern)"')
assert_eq "MYPROJ-99" "$out" "key pattern still matches under legacy single-project config"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
