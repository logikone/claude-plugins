#!/bin/bash
# Locates and merges .jira-workflow.json + .jira-workflow.local.json.
# Source this file; it exports config values as JIRA_* variables.
# Local file values override shared ones (right-side wins in jq merge).

_jw_find_root() {
  # Prefer CLAUDE_PROJECT_DIR, fall back to git root, then PWD
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
    echo "$CLAUDE_PROJECT_DIR"
  elif root=$(git rev-parse --show-toplevel 2>/dev/null); then
    echo "$root"
  else
    echo "$PWD"
  fi
}

_jw_load() {
  local root
  root=$(_jw_find_root)
  local shared="$root/.jira-workflow.json"
  local local_file="$root/.jira-workflow.local.json"

  local shared_json="{}"
  local local_json="{}"
  [ -f "$shared" ]     && shared_json=$(cat "$shared")
  [ -f "$local_file" ] && local_json=$(cat "$local_file")

  # Project-wide settings — local config cannot override these
  # jira_projects (new schema) wins if present; jira_project (legacy, single
  # project) is the fallback so existing configs keep working unmigrated.
  JIRA_PROJECTS=$(
    printf '%s' "$shared_json" | jq -r '
      if ((.jira_projects // []) | length) > 0 then
        .jira_projects | join(" ")
      elif ((.jira_project // "") | length) > 0 then
        .jira_project
      else
        "MYPROJ"
      end
    '
  )
  JIRA_DEFAULT_PROJECT=$(
    printf '%s' "$shared_json" | jq -r '
      if ((.default_project // "") | length) > 0 then
        .default_project
      elif ((.jira_project // "") | length) > 0 then
        .jira_project
      elif ((.jira_projects // []) | length) > 0 then
        .jira_projects[0]
      else
        "MYPROJ"
      end
    '
  )
  JIRA_STANCE=$(printf '%s' "$shared_json"     | jq -r '.agile_stance    // "pragmatic"')
  JIRA_POINTS=$(printf '%s' "$shared_json"     | jq -r '.points_scale    // "tshirt"')
  JIRA_SPRINT_AUTO=$(printf '%s' "$shared_json"| jq -r '.sprint_auto_add // false')

  # Per-developer: local only
  JIRA_USER_PREFIX=$(printf '%s' "$local_json" | jq -r '.user_prefix // ""')

  # branch_excludes: project list + local additions (additive, never replaced)
  JIRA_BRANCH_EXCLUDES=$(
    jq -rn \
      --argjson s "$shared_json" \
      --argjson l "$local_json" \
      '($s.branch_excludes // ["main","master"]) + ($l.branch_excludes // []) | unique | .[]'
  )

  export JIRA_PROJECTS JIRA_DEFAULT_PROJECT JIRA_STANCE JIRA_POINTS JIRA_SPRINT_AUTO JIRA_USER_PREFIX JIRA_BRANCH_EXCLUDES
}

# Prints the ref to diff against when looking for commits on this branch,
# e.g. "origin/main". The default branch is a property of the repository, not
# a name this plugin gets to assume: a repo on master, develop, or trunk
# would otherwise make every `git log origin/main..HEAD` fail into an empty
# result with stderr suppressed, so trailer detection silently finds nothing.
#
# Resolution order: origin/HEAD's symref (what the remote reports), then an
# existing origin/main or origin/master, then HEAD. The HEAD fallback covers
# a repo with no remote at all — `HEAD..HEAD` is empty, which is the honest
# answer when there is nothing to compare against.
#
# The symref is verified before it is returned. A stale origin/HEAD is the
# common case for exactly the repos this helper exists for: after a remote
# renames master to main (or back), refs/remotes/origin/HEAD keeps pointing
# at the old name until someone runs `git remote set-head origin -a`. An
# unverified stale symref would reproduce the same silent-empty-result bug
# one level down.
jw_default_branch() {
  local ref
  if ref=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) \
    && [ -n "$ref" ] \
    && git rev-parse --verify --quiet "$ref" >/dev/null 2>&1; then
    printf '%s' "$ref"
    return 0
  fi
  for ref in origin/main origin/master; do
    if git rev-parse --verify --quiet "$ref" >/dev/null 2>&1; then
      printf '%s' "$ref"
      return 0
    fi
  done
  printf 'HEAD'
  return 0
}

# Returns 0 (true) if the given branch matches any configured exclude glob
jw_branch_excluded() {
  local branch="$1"
  local glob
  while IFS= read -r glob; do
    [ -z "$glob" ] && continue
    # shellcheck disable=SC2254
    case "$branch" in
      $glob) return 0 ;;
    esac
  done <<< "$JIRA_BRANCH_EXCLUDES"
  return 1
}

# Returns a regex alternation of all configured project keys, e.g.
# "(WEB|API|MOBILE)-[0-9]+". Used by hooks to detect any configured
# project's issue key in a branch name or commit trailer.
jw_key_pattern() {
  local alternation
  alternation=$(echo "$JIRA_PROJECTS" | tr ' ' '|')
  printf '(%s)-[0-9]+' "$alternation"
}

# Per-session state file paths.
# Each session writes its own state file under <git-dir>/jira-workflow/ so
# concurrent sessions in the same working tree do not stomp each other's
# state-change detection. Git worktrees are already isolated because
# `git rev-parse --git-dir` returns the linked worktree's gitdir.

# Returns the state directory path. Does not create the directory; callers
# that need to write must `mkdir -p` first.
jw_state_dir() {
  local base
  base=$(git rev-parse --absolute-git-dir 2>/dev/null || echo "${TMPDIR:-/tmp}")
  printf '%s/jira-workflow' "$base"
}

# Returns the per-session state file path. Accepts a session_id; falls back
# to "pid-$$" when empty so a hook missing a session_id from its stdin
# payload still functions (just without cross-session isolation).
jw_state_file_path() {
  local session_id="${1:-}"
  [ -z "$session_id" ] && session_id="pid-$$"
  printf '%s/state-%s' "$(jw_state_dir)" "$session_id"
}

# Removes state files older than $1 days (default 30) from the state dir.
# No-op if the dir doesn't exist. Bounded by the file count in the dir.
jw_cleanup_stale_state() {
  local dir
  dir=$(jw_state_dir)
  local days="${1:-30}"
  [ -d "$dir" ] || return 0
  find "$dir" -maxdepth 1 -name 'state-*' -type f -mtime "+$days" -delete 2>/dev/null || true
}

_jw_load
