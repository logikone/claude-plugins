#!/bin/bash
# Locates and reads .jira-workflow.json + .jira-workflow.local.json.
# Source this file; it exports config values as JIRA_* variables.
# Project-wide settings come from the shared file only. The local file supplies
# user_prefix and extra branch_excludes. A file that is not one JSON object
# reads as {}, because a hook must never fail on a bad config.

_jw_find_root() {
  # Prefer CLAUDE_PROJECT_DIR, fall back to git root, then PWD. Both are
  # candidates, not answers — the worktree rule below applies to either.
  # Claude Code sets CLAUDE_PROJECT_DIR for every hook, and in a worktree
  # session it names the worktree, so the hooks hit this rule too.
  local root
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
    root="$CLAUDE_PROJECT_DIR"
  elif ! root=$(git rev-parse --show-toplevel 2>/dev/null); then
    echo "$PWD"
    return
  fi

  # A linked worktree has its own toplevel but shares the main checkout's .git
  # directory, and the shared config sits beside that directory. Without this
  # fallback a worktree session reads no config at all and substitutes the
  # MYPROJ placeholder, which fails silently under a wrong project key.
  #
  # The fallback tests the shared file only, not either config file. The
  # shared file carries jira_projects, so a local file alone cannot make a
  # root configured. A worktree that carries its own shared config wins, and
  # so does a worktree of an unconfigured repo.
  if [ ! -f "$root/.jira-workflow.json" ]; then
    local common main
    # Ask the candidate root, not $PWD. A hook can run from anywhere.
    # --path-format=absolute needs git 2.31. On an older git the command
    # fails and the function returns the candidate, which is today's behavior.
    if common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
      main=$(dirname "$common")
      if [ -f "$main/.jira-workflow.json" ]; then
        echo "$main"
        return
      fi
    fi
  fi

  echo "$root"
}

# Prints the file's JSON when it holds one object. Prints {} for a missing,
# empty, unparseable, or non-object file. A hook must never fail on a bad
# config, so every such file reads as no settings. A project or branch key of
# the wrong type, such as a string jira_projects, is dropped and reads as unset.
# jw-config.sh stops the skill with an error for the same value.
_jw_read_object() {
  local file="$1" content
  if [ -f "$file" ] && content=$(jq -sec '
    def strings: type == "array" and all(.[]; type == "string");
    if length == 1 and (.[0] | type) == "object" then
      .[0]
      | if .jira_projects != null and (.jira_projects | strings | not) then del(.jira_projects) else . end
      | if .jira_project != null and (.jira_project | type) != "string" then del(.jira_project) else . end
      | if .default_project != null and (.default_project | type) != "string" then del(.default_project) else . end
      | if .branch_excludes != null and (.branch_excludes | strings | not) then del(.branch_excludes) else . end
    else empty end' "$file" 2>/dev/null); then
    printf '%s' "$content"
  else
    printf '{}'
  fi
}

_jw_load() {
  local root
  root=$(_jw_find_root)

  local shared_json local_json
  shared_json=$(_jw_read_object "$root/.jira-workflow.json")
  local_json=$(_jw_read_object "$root/.jira-workflow.local.json")

  # Project-wide settings — local config cannot override these
  # jira_projects (new schema) wins if present; jira_project (legacy, single
  # project) is the fallback so existing configs keep working unmigrated.
  JIRA_PROJECTS=$(
    printf '%s' "$shared_json" | jq -r '
      (.jira_projects // [] | map(select(. != null and . != ""))) as $list
      | if ($list | length) > 0 then
        $list | join(" ")
      elif ((.jira_project // "") | length) > 0 then
        .jira_project
      else
        "MYPROJ"
      end
    '
  )
  JIRA_DEFAULT_PROJECT=$(
    printf '%s' "$shared_json" | jq -r '
      (.jira_projects // [] | map(select(. != null and . != ""))) as $list
      | if ((.default_project // "") | length) > 0 then
        .default_project
      elif ($list | length) > 0 then
        $list[0]
      elif ((.jira_project // "") | length) > 0 then
        .jira_project
      else
        "MYPROJ"
      end
    '
  )
  # True only when the shared config names a project. The MYPROJ placeholder
  # above is a fallback, not a project, so a hook that nags must check this.
  JIRA_CONFIGURED=$(
    printf '%s' "$shared_json" | jq -r '
      (.jira_projects // [] | map(select(. != null and . != ""))) as $list
      | if ($list | length) > 0 or ((.jira_project // "") | length) > 0
      then "true" else "false" end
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

  export JIRA_PROJECTS JIRA_DEFAULT_PROJECT JIRA_CONFIGURED JIRA_STANCE JIRA_POINTS JIRA_SPRINT_AUTO JIRA_USER_PREFIX JIRA_BRANCH_EXCLUDES
}

# Runs a command under a time limit, as timeout(1) does: exit 124 on expiry.
# Stock macOS has no timeout. Homebrew coreutils installs it as timeout or as
# gtimeout, so use either, and fall back to a watchdog when neither exists.
jw_timeout() {
  if command -v timeout >/dev/null 2>&1; then
    timeout "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$@"
  else
    _jw_timeout_fallback "$@"
  fi
}

# The watchdog sends SIGTERM at the limit. Its output goes to /dev/null so it
# cannot hold open a pipe that the caller reads after the command ends. A
# command that dies of SIGTERM for another reason also reads as 124.
_jw_timeout_fallback() {
  local secs="$1" pid watcher rc
  shift
  "$@" &
  pid=$!
  ( sleep "$secs"; kill "$pid" 2>/dev/null ) >/dev/null 2>&1 &
  watcher=$!
  # The group redirect also hides the shell's "Terminated" notice.
  { wait "$pid"; } 2>/dev/null && rc=0 || rc=$?
  kill "$watcher" 2>/dev/null || true
  { wait "$watcher"; } 2>/dev/null || true
  [ "$rc" -eq 143 ] && rc=124
  return "$rc"
}

# Prints the output of a PostToolUse Bash payload: stdout, a newline, stderr.
# Claude Code puts a Bash result in tool_response.{stdout,stderr}. The payload
# has no tool_result key, so a hook that reads that key sees nothing. Prints an
# empty line when the payload has no tool_response.
jw_tool_output() {
  printf '%s' "$1" \
    | jq -r '.tool_response | if type == "string" then .
      elif type == "object" then [.stdout, .stderr, .output] | map(strings) | join("\n")
      else "" end' 2>/dev/null \
    || true
}

# Prints the ref to compare against HEAD, for example "origin/main".
#
# The repository sets its default branch. This plugin must not assume the
# name. On a repo that uses master, develop, or trunk, the command
# `git log origin/main..HEAD` fails. The callers discard stderr, so the empty
# result looks like "no trailers found".
#
# Order: the origin/HEAD symref, then origin/main, then origin/master, then
# HEAD. HEAD covers a repo with no remote, because HEAD..HEAD is empty.
#
# Verify the symref before you return it. A remote rename leaves
# refs/remotes/origin/HEAD on the old name until someone runs
# `git remote set-head origin -a`. An unverified symref repeats the same
# silent failure.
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
  base=$(git rev-parse --absolute-git-dir 2>/dev/null || pwd -P)
  if [ -n "${PLUGIN_DATA:-}" ]; then
    printf '%s/worktrees/%s' "$PLUGIN_DATA" "$(printf '%s' "$base" | git hash-object --stdin)"
    return
  fi
  git rev-parse --git-dir >/dev/null 2>&1 || base="${TMPDIR:-/tmp}"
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

# Returns the path of the "Skip for now" flag for one session. The flag is per
# session, so a skip in one session or repo does not silence another. Prints
# nothing when the session id is empty: with no id there is no flag to name.
jw_skip_flag_path() {
  local session_id="${1:-}"
  [ -n "$session_id" ] || return 0
  printf '%s/jira-skip-%s' "${TMPDIR:-/tmp}" "$session_id"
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
