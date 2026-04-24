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

  # Build merged JSON — start with empty object, overlay each file present
  local merged="{}"
  [ -f "$shared" ]     && merged=$(jq -s '.[0] * .[1]' <(echo "$merged") "$shared")
  [ -f "$local_file" ] && merged=$(jq -s '.[0] * .[1]' <(echo "$merged") "$local_file")

  # Export values with JIRA_ prefix
  JIRA_PROJECT=$(echo "$merged"    | jq -r '.jira_project    // "MYPROJ"')
  JIRA_STANCE=$(echo "$merged"     | jq -r '.agile_stance    // "pragmatic"')
  JIRA_POINTS=$(echo "$merged"     | jq -r '.points_scale    // "tshirt"')
  JIRA_SPRINT_AUTO=$(echo "$merged"| jq -r '.sprint_auto_add // false')
  JIRA_USER_PREFIX=$(echo "$merged"| jq -r '.user_prefix     // ""')

  # branch_excludes as newline-separated list for easy iteration
  JIRA_BRANCH_EXCLUDES=$(echo "$merged" | jq -r '(.branch_excludes // ["main","master"]) | .[]')

  export JIRA_PROJECT JIRA_STANCE JIRA_POINTS JIRA_SPRINT_AUTO JIRA_USER_PREFIX JIRA_BRANCH_EXCLUDES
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

_jw_load
