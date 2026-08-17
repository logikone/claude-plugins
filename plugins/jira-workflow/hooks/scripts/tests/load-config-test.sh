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

# Run load-config.sh in a fresh tmpdir with the given .jira-workflow.json
# content, then print the given variable name so the caller can capture it.
run_with_config() {
  local json="$1" var="$2"
  local tmpdir
  tmpdir=$(mktemp -d)
  printf '%s' "$json" > "$tmpdir/.jira-workflow.json"
  (
    cd "$tmpdir" || exit 1
    CLAUDE_PROJECT_DIR="$tmpdir" bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      printf '%s' \"\${$var:-}\"
    "
  )
  rm -rf "$tmpdir"
}

# --- New schema: jira_projects + default_project ---
out=$(run_with_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' JIRA_PROJECTS)
assert_eq "WEB API" "$out" "JIRA_PROJECTS exports the configured list (new schema)"

out=$(run_with_config '{"jira_projects": ["WEB", "API"], "default_project": "API"}' JIRA_DEFAULT_PROJECT)
assert_eq "API" "$out" "JIRA_DEFAULT_PROJECT exports the configured default (new schema)"

# --- Legacy schema: single jira_project string, no jira_projects ---
out=$(run_with_config '{"jira_project": "MYPROJ"}' JIRA_PROJECTS)
assert_eq "MYPROJ" "$out" "JIRA_PROJECTS falls back to a single-entry list from legacy jira_project"

out=$(run_with_config '{"jira_project": "MYPROJ"}' JIRA_DEFAULT_PROJECT)
assert_eq "MYPROJ" "$out" "JIRA_DEFAULT_PROJECT falls back to the legacy jira_project value"

# --- No config at all ---
out=$(run_with_config '{}' JIRA_PROJECTS)
assert_eq "MYPROJ" "$out" "JIRA_PROJECTS falls back to the MYPROJ placeholder when unset"

out=$(run_with_config '{}' JIRA_DEFAULT_PROJECT)
assert_eq "MYPROJ" "$out" "JIRA_DEFAULT_PROJECT falls back to the MYPROJ placeholder when unset"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
