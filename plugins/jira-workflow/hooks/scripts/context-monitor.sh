#!/bin/bash
# Ambient Jira context monitor.
# Runs on every UserPromptSubmit but only emits when git state has changed
# since session start. Silent (exit 0) when nothing has changed.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null || true)

skip_flag=$(jw_skip_flag_path "$session_id")
[ -n "$skip_flag" ] && [ -f "$skip_flag" ] && exit 0

state_dir=$(jw_state_dir)
mkdir -p "$state_dir"
state_file=$(jw_state_file_path "$session_id")

branch=$(git branch --show-current 2>/dev/null || echo "")

key_pattern="$(jw_key_pattern)"
issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")
# Read the default branch from the repo. See load-config.sh.
default_branch=$(jw_default_branch)
commit_keys=$(
  jw_timeout 5 git log "${default_branch}..HEAD" --format="%B" 2>/dev/null \
    | grep -oE "Jira-Issue:[[:space:]]*${key_pattern}" \
    | grep -oE "$key_pattern" \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

current_state="${branch}|${issue_in_branch}|${commit_keys}"
prev_state=$(cat "$state_file" 2>/dev/null || true)

[ "$current_state" = "$prev_state" ] && exit 0

# Record the new state before any decision to stay silent. A skipped emit
# still advances the baseline, so the next change compares against reality.
printf '%s\n' "$current_state" > "$state_file"

# The branch changed, but that does not always mean the Jira context changed.
# Stay silent when the issue identity — the key in the branch plus the keys in
# the commits — is unchanged and non-empty. Entering or leaving a git worktree
# switches the branch twice through no user intent, and both switches resolve
# to the same known key.
current_identity=$(printf '%s' "$current_state" | cut -d'|' -f2-)
prev_identity=$(printf '%s' "$prev_state" | cut -d'|' -f2-)
if [ -n "$prev_state" ] \
  && [ "$current_identity" = "$prev_identity" ] \
  && [ -n "${issue_in_branch}${commit_keys}" ]; then
  exit 0
fi

# Silent inside a worktree checkout for the same reason: the cwd move is
# tooling, not a context switch the user made.
case "$cwd" in
  */.claude/worktrees/*) exit 0 ;;
esac

if [ -n "$issue_in_branch" ]; then
  jira_status="key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="keys in commits: ${commit_keys}"
else
  jira_status="no key detected"
fi

# The message sits in a function, not in $(cat <<EOF ...). Bash 3.2, the stock
# macOS bash, cannot parse an apostrophe inside a heredoc nested in $(...).
_context_update() {
  cat <<EOF
[Jira context update — address the user's request first]
Branch: ${branch:-none} | ${jira_status}

State changed since session start. If a Jira key is now detected and
wasn't before, note it passively after addressing the user's request.
If no key is detected and meaningful work appears in progress, /jira-find
can take a short summary of recent conversation to suggest matching issues
— pass that summary as the free-text argument.
EOF
}
context=$(_context_update)

suppress='"suppressOutput": true, '
[ -z "${PLUGIN_ROOT:-}" ] || suppress=""
printf '{"continue": true, %s"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": %s}}' \
  "$suppress" "$(printf '%s' "$context" | jq -Rs .)"
