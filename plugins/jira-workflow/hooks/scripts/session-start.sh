#!/bin/bash
# Inject Jira context once at session start.
# Stores git state snapshot for change detection by context-monitor.sh.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

# Read session_id from JSON payload on stdin. Falls back silently if absent.
payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)

branch=$(git branch --show-current 2>/dev/null || echo "")

key_pattern="$(jw_key_pattern)"
issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")
# Read the default branch from the repo. See load-config.sh.
default_branch=$(jw_default_branch)
commit_keys=$(
  git log "${default_branch}..HEAD" --format="%B" 2>/dev/null \
    | grep -oE "Jira-Issue:[[:space:]]*${key_pattern}" \
    | grep -oE "$key_pattern" \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

state_dir=$(jw_state_dir)
mkdir -p "$state_dir"
state_file=$(jw_state_file_path "$session_id")
jw_cleanup_stale_state 30
printf '%s|%s|%s\n' "$branch" "$issue_in_branch" "$commit_keys" > "$state_file"

if [ -n "$issue_in_branch" ]; then
  jira_status="Jira key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="Jira keys in commits: ${commit_keys}"
else
  jira_status="No Jira key detected"
fi

# The message sits in a function, not in $(cat <<EOF ...). Bash 3.2, the stock
# macOS bash, cannot parse an apostrophe inside a heredoc nested in $(...).
_session_context() {
  cat <<EOF
[Jira context — address the user's request first]
Branch: ${branch:-none} | ${jira_status}

Use your judgment: if meaningful work is clearly in progress (not a trivial
or very early exchange) AND no Jira issue is yet associated, offer to help
after addressing the user's primary request. When you do, use the host question prompt or ask in chat
with these options:
  - Find or create using current context
  - I have the key (they type ${JIRA_DEFAULT_PROJECT}-XXXX)${skip_option}
  + Other / free-text (automatic — user types a description to search by)
If a Jira key is already known, note it passively and do not ask again.
When you offer /jira-find here, include a brief description of what's been
discussed in this session so the search uses conversation content, not just
git state.
EOF
}
skip_flag=$(jw_skip_flag_path "$session_id")
if [ -n "$skip_flag" ]; then
  skip_option=$'\n'"  - Skip for now (create the file ${skip_flag})"
else
  skip_option=""
fi
context=$(_session_context)

printf '{"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
