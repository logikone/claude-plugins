#!/bin/bash
# Fires when Claude creates a new git branch.
# Extracts a DEMO key and suggests running jira-start, or jira-find if no key.
set -euo pipefail

input=$(cat)
tool_name=$(echo "$input" | jq -r '.tool_name // ""')
tool_input_cmd=$(echo "$input" | jq -r '.tool_input.command // ""')
tool_result=$(echo "$input" | jq -r '.tool_result // ""')

# Only relevant for Bash tool
[ "$tool_name" != "Bash" ] && exit 0

# Only relevant for branch creation commands
echo "$tool_input_cmd" | grep -qE 'git (checkout -b|switch -c|branch [[:space:]][^-])' || exit 0

# Don't fire if the command failed (non-zero hint in result or "error" text)
echo "$tool_result" | grep -qi 'error\|already exists\|fatal' && exit 0

# Get the current branch (should be the newly created one)
new_branch=$(git branch --show-current 2>/dev/null || echo "")
[ -z "$new_branch" ] && exit 0

# Extract DEMO key from branch name
demo_key=$(echo "$new_branch" | grep -oE 'DEMO-[0-9]+' | head -1 || echo "")

if [ -n "$demo_key" ]; then
  msg="Branch created: ${new_branch}. Jira issue ${demo_key} identified from branch name. Run /jira-workflow:jira-start ${demo_key} to verify quality, check sprint placement, and transition to In Progress."
else
  msg="Branch created: ${new_branch}. No DEMO key found in branch name. Run /jira-workflow:jira-find to associate this work with a Jira issue, or rename the branch to include one (e.g. user/PROJ-1234-short-description)."
fi

printf '{"continue": true, "suppressOutput": false, "systemMessage": %s}' \
  "$(echo "$msg" | jq -Rs .)"
