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

# --- jw_default_branch: derived from the repo, never assumed ---
# Builds a throwaway repo and writes remote-tracking refs by hand, so the
# cases run offline. The plugin's hooks diff against this ref to find
# Jira-Issue trailers; on a non-main repo the old hardcoded origin/main
# produced an empty result with no error, so these cases guard a silent
# failure rather than a loud one.
run_default_branch() {
  local setup="$1"
  local tmpdir
  tmpdir=$(mktemp -d)
  (
    cd "$tmpdir" || exit 1
    git init -q .
    git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    eval "$setup"
    bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      jw_default_branch
    "
  ) 2>/dev/null
  rm -rf "$tmpdir"
}

out=$(run_default_branch '
  git update-ref refs/remotes/origin/develop HEAD
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
')
assert_eq "origin/develop" "$out" "jw_default_branch follows origin/HEAD when the remote reports one"

out=$(run_default_branch '
  git update-ref refs/remotes/origin/master HEAD
')
assert_eq "origin/master" "$out" "jw_default_branch falls back to origin/master when no symref exists"

out=$(run_default_branch '
  git update-ref refs/remotes/origin/main HEAD
  git update-ref refs/remotes/origin/master HEAD
')
assert_eq "origin/main" "$out" "jw_default_branch prefers origin/main over origin/master in the fallback order"

out=$(run_default_branch 'true')
assert_eq "HEAD" "$out" "jw_default_branch returns HEAD when the repo has no remote refs at all"

# A symref pointing at a branch that no longer exists is the master->main
# rename case: origin/HEAD goes stale until `git remote set-head origin -a`
# runs. Returning it unverified would reproduce the silent empty result this
# helper exists to prevent, so it falls through to the ref chain instead.
out=$(run_default_branch '
  git update-ref refs/remotes/origin/main HEAD
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone
')
assert_eq "origin/main" "$out" "jw_default_branch skips a stale origin/HEAD symref and falls through to the ref chain"

out=$(run_default_branch '
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone
')
assert_eq "HEAD" "$out" "a stale symref with no usable ref behind it lands on the empty HEAD range, not a broken ref"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
