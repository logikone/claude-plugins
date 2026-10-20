#!/bin/bash
# Soft-warns when Claude makes a git commit without a Jira-Issue: trailer.
# Fires on every PostToolUse/Bash call — exits immediately if not a git commit.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

# A repo with no Jira project in its config has no trailer to require.
[ "$JIRA_CONFIGURED" = "true" ] || exit 0

input=$(cat) || exit 0
tool_name=$(echo "$input" | jq -r '.tool_name // ""' 2>/dev/null) || exit 0
tool_input_cmd=$(echo "$input" | jq -r '.tool_input.command // ""' 2>/dev/null) || true
tool_output=$(jw_tool_output "$input")

[ "$tool_name" != "Bash" ] && exit 0

echo "$tool_input_cmd" | grep -q 'git commit' || exit 0

echo "$tool_output" | grep -qE '\[.+[[:space:]][a-f0-9]+\]' || exit 0

branch=$(git branch --show-current 2>/dev/null || echo "")

# Skip excluded branches
jw_branch_excluded "$branch" && exit 0

commit_msg=$(git log -1 --format="%B" 2>/dev/null || echo "")

echo "$commit_msg" | grep -q 'Jira-Issue:' && exit 0

key_pattern="$(jw_key_pattern)"
issue_key=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")

if [ -n "$issue_key" ]; then
  suggestion="Based on branch name, the trailer should be: Jira-Issue: ${issue_key}"
else
  suggestion="Add a Jira-Issue: ${JIRA_DEFAULT_PROJECT}-XXXX trailer — run /jira-workflow:jira-find if you need to identify the issue."
fi

msg="No Jira-Issue trailer found in commit $(git log -1 --format='%h' 2>/dev/null || echo '(unknown)'). ${suggestion}"

printf '{"continue": true, "suppressOutput": false, "systemMessage": %s}' \
  "$(echo "$msg" | jq -Rs .)"
