#!/bin/bash
# Soft-warns when Claude makes a git commit without a Jira-Issue: trailer.
# Fires on every PostToolUse/Bash call — exits immediately if not a git commit.
set -euo pipefail

input=$(cat) || exit 0
tool_name=$(echo "$input" | jq -r '.tool_name // ""' 2>/dev/null) || exit 0
tool_input_cmd=$(echo "$input" | jq -r '.tool_input.command // ""' 2>/dev/null) || true
tool_result=$(echo "$input" | jq -r '.tool_result // ""' 2>/dev/null) || true

# Only relevant for Bash tool
[ "$tool_name" != "Bash" ] && exit 0

# Only relevant for git commit commands
echo "$tool_input_cmd" | grep -q 'git commit' || exit 0

# Only warn when the commit actually succeeded (output has "[branch abc1234]" pattern)
echo "$tool_result" | grep -qE '\[.+[[:space:]][a-f0-9]+\]' || exit 0

# Read the last commit message body
commit_msg=$(git log -1 --format="%B" 2>/dev/null || echo "")

# If Jira-Issue trailer is present, nothing to do
echo "$commit_msg" | grep -q 'Jira-Issue:' && exit 0

# Build a helpful suggestion using the branch name if available
branch=$(git branch --show-current 2>/dev/null || echo "")
demo_key=$(echo "$branch" | grep -oE 'DEMO-[0-9]+' | head -1 || echo "")

if [ -n "$demo_key" ]; then
  suggestion="Based on branch name, the trailer should be: Jira-Issue: ${demo_key}"
else
  suggestion="Add a Jira-Issue: PROJ-XXXX trailer — run /jira-workflow:jira-find if you need to identify the issue."
fi

msg="No Jira-Issue trailer found in commit $(git log -1 --format='%h' 2>/dev/null || echo '(unknown)'). ${suggestion}"

printf '{"continue": true, "suppressOutput": false, "systemMessage": %s}' \
  "$(echo "$msg" | jq -Rs .)"
