#!/bin/bash
# Ambient Jira context monitor.
# Runs on every UserPromptSubmit but only emits when git state has changed
# since session start. Silent (exit 0) when nothing has changed.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)

[ -f "${TMPDIR:-/tmp}/jira-skip-session" ] && exit 0

state_dir=$(jw_state_dir)
mkdir -p "$state_dir"
state_file=$(jw_state_file_path "$session_id")

branch=$(git branch --show-current 2>/dev/null || echo "")

key_pattern="$(jw_key_pattern)"
issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")
# Derived, not assumed: see jw_default_branch in load-config.sh.
default_branch=$(jw_default_branch)
commit_keys=$(
  timeout 5 git log "${default_branch}..HEAD" --format="%B" 2>/dev/null \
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

printf '%s\n' "$current_state" > "$state_file"

if [ -n "$issue_in_branch" ]; then
  jira_status="key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="keys in commits: ${commit_keys}"
else
  jira_status="no key detected"
fi

context=$(cat <<EOF
[Jira context update — address the user's request first]
Branch: ${branch:-none} | ${jira_status}

State changed since session start. If a Jira key is now detected and
wasn't before, note it passively after addressing the user's request.
If no key is detected and meaningful work appears in progress, /jira-find
can take a short summary of recent conversation to suggest matching issues
— pass that summary as the free-text argument.
EOF
)

printf '{"continue": true, "suppressOutput": true, "hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
