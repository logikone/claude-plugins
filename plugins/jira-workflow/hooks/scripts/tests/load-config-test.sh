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
  # A third argument, even an empty one, also writes the local config file.
  if [[ $# -ge 3 ]]; then printf '%s' "$3" > "$tmpdir/.jira-workflow.local.json"; fi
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

# --- Unreadable config reads as {} ---
# A hook must never fail on a bad config file. Each of these reads as an empty
# object, so the settings fall back to their defaults.
for bad in '' '[]' '"str"' 'null' '{not json' '{"a":1}{"b":2}'; do
  out=$(run_with_config "$bad" JIRA_PROJECTS)
  assert_eq "MYPROJ" "$out" "JIRA_PROJECTS falls back to the placeholder for shared config '$bad'"
done

out=$(run_with_config '{}' JIRA_BRANCH_EXCLUDES '[]')
assert_eq $'main\nmaster' "$out" "JIRA_BRANCH_EXCLUDES keeps the defaults when the local config is not an object"

# default_project is a member of jira_projects. A leftover legacy jira_project
# must not outrank the list.
out=$(run_with_config '{"jira_project": "OLD", "jira_projects": ["WEB", "API"]}' JIRA_DEFAULT_PROJECT)
assert_eq "WEB" "$out" "JIRA_DEFAULT_PROJECT is the first listed project when both schemas are set"

# An empty entry in jira_projects is not a project. It would add an empty
# alternative to the key pattern, and "(WEB|)-[0-9]+" matches a bare "-12".
out=$(run_with_config '{"jira_projects": ["WEB", "", "API"]}' JIRA_PROJECTS)
assert_eq "WEB API" "$out" "JIRA_PROJECTS drops empty entries from jira_projects"
out=$(run_with_config '{"jira_projects": ["", ""], "jira_project": "WEB"}' JIRA_PROJECTS)
assert_eq "WEB" "$out" "a list of only empty entries falls back to the legacy jira_project"

# A value of the wrong type reads as unset, and stderr stays clean. A hook must
# not fail, and a jq error on stderr would reach the user as hook output. Each
# call merges stderr into the capture, so the assertion also proves it is empty.
out=$(run_with_config '{"jira_projects": "WEB"}' JIRA_CONFIGURED 2>&1)
assert_eq "false" "$out" "a string jira_projects reads as unset"
out=$(run_with_config '{"jira_projects": "WEB"}' JIRA_PROJECTS 2>&1)
assert_eq "MYPROJ" "$out" "a string jira_projects leaves the placeholder, with no jq noise"
out=$(run_with_config '{"jira_projects": [5, "WEB"]}' JIRA_CONFIGURED 2>&1)
assert_eq "false" "$out" "a jira_projects list with a non-string entry reads as unset"
out=$(run_with_config '{"jira_projects": ["WEB"], "branch_excludes": "main"}' JIRA_BRANCH_EXCLUDES 2>&1)
assert_eq $'main\nmaster' "$out" "a string branch_excludes keeps the defaults, with no jq noise"
out=$(run_with_config '{"jira_projects": ["WEB"], "default_project": ["API"]}' JIRA_DEFAULT_PROJECT 2>&1)
assert_eq "WEB" "$out" "an array default_project falls back to the first listed project"

# --- JIRA_CONFIGURED ---
# The hooks that nag about a missing trailer stay silent unless the repo names
# a Jira project. The MYPROJ placeholder is not a project.
out=$(run_with_config '{"jira_projects": ["WEB"]}' JIRA_CONFIGURED)
assert_eq "true" "$out" "JIRA_CONFIGURED is true when jira_projects names a project"

out=$(run_with_config '{"jira_project": "WEB"}' JIRA_CONFIGURED)
assert_eq "true" "$out" "JIRA_CONFIGURED is true when the legacy jira_project names a project"

for unconfigured in '{}' '{"agile_stance": "textbook"}' '{"jira_projects": []}' '[]' '{not json'; do
  out=$(run_with_config "$unconfigured" JIRA_CONFIGURED)
  assert_eq "false" "$out" "JIRA_CONFIGURED is false for shared config '$unconfigured'"
done

# --- _jw_timeout_fallback ---
# Stock macOS has no timeout. The fallback must cap a hung command, release
# the pipe once the command ends, and pass the exit code through.
run_fallback() {
  bash -c "source '$SCRIPTS_DIR/load-config.sh'; _jw_timeout_fallback $*"
}

start=$SECONDS
run_fallback 1 sleep 10 >/dev/null 2>&1
rc=$?
elapsed=$((SECONDS - start))
assert_eq "124/fast" "$rc/$([[ $elapsed -lt 5 ]] && echo fast || echo "${elapsed}s")" \
  "_jw_timeout_fallback stops a command that outlives its limit and exits 124, as timeout does"

start=$SECONDS
out=$(run_fallback 5 echo hi | cat)
elapsed=$((SECONDS - start))
assert_eq "hi/fast" "$out/$([[ $elapsed -lt 3 ]] && echo fast || echo "${elapsed}s")" \
  "_jw_timeout_fallback releases the pipe when the command ends first"

run_fallback 5 sh -c "'exit 3'" >/dev/null 2>&1
assert_eq "3" "$?" "_jw_timeout_fallback passes the command's exit code through"

# --- jw_default_branch ---
# Each case builds a throwaway repo and writes remote-tracking refs by hand,
# so the cases run offline. The hooks compare against this ref to find
# Jira-Issue trailers. The earlier hardcoded origin/main returned an empty
# result and no error, so these cases guard a silent failure.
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

# A symref can point at a deleted branch after a master-to-main rename.
# origin/HEAD stays stale until someone runs `git remote set-head origin -a`.
# An unverified symref repeats the silent failure, so the function falls
# through to the ref chain.
out=$(run_default_branch '
  git update-ref refs/remotes/origin/main HEAD
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone
')
assert_eq "origin/main" "$out" "jw_default_branch skips a stale origin/HEAD symref and falls through to the ref chain"

out=$(run_default_branch '
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone
')
assert_eq "HEAD" "$out" "a stale symref with no usable ref behind it lands on the empty HEAD range, not a broken ref"

# --- _jw_find_root and git worktrees ---
# A linked worktree has its own toplevel but shares the main checkout's .git
# directory, and the config sits beside that. Without a common-dir fallback,
# every worktree session reads the MYPROJ placeholder and reports the project
# as unconfigured. The user starts most tasks in a worktree, so that silent
# substitution hits nearly every session.
#
# Each case builds a throwaway main checkout plus a linked worktree under one
# temporary directory, runs _jw_find_root from the named subdirectory, and
# prints the result relative to that directory. The relative form keeps the
# assertions readable and sidesteps the macOS /var vs /private/var realpath
# difference.
#
# CLAUDE_PROJECT_DIR is cleared unless the case names a directory for it. Claude
# Code sets that variable for every hook, and in a worktree session it names the
# worktree, so the worktree rule must hold on that path too.
run_find_root() {
  local setup="$1" rundir="$2" projectdir="${3:-}"
  local tmpdir
  tmpdir=$(mktemp -d)
  (
    cd "$tmpdir" || exit 1
    tmpdir=$(pwd -P)
    git init -q main
    git -C main -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    eval "$setup"
    cd "$tmpdir/$rundir" || exit 1
    [ -n "$projectdir" ] && projectdir="$tmpdir/$projectdir"
    root=$(CLAUDE_PROJECT_DIR="$projectdir" bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      _jw_find_root
    ")
    root=$(cd "$root" && pwd -P)
    printf '%s' "${root#"$tmpdir"/}"
  ) 2>/dev/null
  rm -rf "$tmpdir"
}

ADD_WT='git -C main worktree add -q -b wt ../wt'

out=$(run_find_root "printf '{}' > main/.jira-workflow.json; $ADD_WT" wt)
assert_eq "main" "$out" "_jw_find_root resolves a linked worktree to the main checkout that holds the config"

out=$(run_find_root "printf '{}' > main/.jira-workflow.json; $ADD_WT; printf '{}' > wt/.jira-workflow.json" wt)
assert_eq "wt" "$out" "a worktree that carries its own config keeps its own root"

# No config anywhere: the worktree stays its own root rather than silently
# adopting the main checkout, so jira-setup writes where the session runs.
out=$(run_find_root "$ADD_WT" wt)
assert_eq "wt" "$out" "a worktree stays its own root when no shared config exists anywhere"

out=$(run_find_root "printf '{}' > main/.jira-workflow.json; $ADD_WT" main)
assert_eq "main" "$out" "a plain checkout resolves to its own toplevel"

out=$(run_find_root "printf '{}' > main/.jira-workflow.json; mkdir -p main/sub/deep" main/sub/deep)
assert_eq "main" "$out" "a subdirectory of a plain checkout resolves to the toplevel"

# Claude Code sets CLAUDE_PROJECT_DIR for every hook. In a worktree session it
# names the worktree, so the hooks reach _jw_find_root with the wrong root
# already in hand. The variable is a candidate, not an answer.
out=$(run_find_root "printf '{}' > main/.jira-workflow.json; $ADD_WT" wt wt)
assert_eq "main" "$out" "CLAUDE_PROJECT_DIR naming a worktree still resolves to the main checkout"

out=$(run_find_root "printf '{}' > main/.jira-workflow.json; $ADD_WT; printf '{}' > wt/.jira-workflow.json" wt wt)
assert_eq "wt" "$out" "CLAUDE_PROJECT_DIR naming a worktree with its own config keeps that root"

out=$(run_find_root 'mkdir -p loose' loose)
assert_eq "loose" "$out" "a directory outside any repository falls back to PWD"


echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
