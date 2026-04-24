#!/bin/bash
# Fires when Claude creates a new git branch.
# Extracts a project key from the branch name and suggests running jira-start.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh"

input=$(cat)
tool_name=$(echo "$input" | jq -r '.tool_name // ""')
tool_input_cmd=$(echo "$input" | jq -r '.tool_input.command // ""')
tool_result=$(echo "$input" | jq -r '.tool_result // ""')

[ "$tool_name" != "Bash" ] && exit 0

echo "$tool_input_cmd" | grep -qE 'git (checkout -b|switch -c|branch[[:space:]]+[^-])' || exit 0

echo "$tool_result" | grep -qi 'error\|already exists\|fatal' && exit 0

new_branch=$(git branch --show-current 2>/dev/null || echo "")
[ -z "$new_branch" ] && exit 0

# Skip excluded branches
jw_branch_excluded "$new_branch" && exit 0

# Extract project key from branch name using the configured project prefix
key_pattern="${JIRA_PROJECT}-[0-9]+"
issue_key=$(echo "$new_branch" | grep -oE "$key_pattern" | head -1 || echo "")

if [ -n "$issue_key" ]; then
  msg="Branch created: ${new_branch}. Jira issue ${issue_key} identified from branch name. Run /jira-workflow:jira-start ${issue_key} to verify quality, check sprint placement, and transition to In Progress."
else
  msg="Branch created: ${new_branch}. No ${JIRA_PROJECT} key found in branch name. Run /jira-workflow:jira-find to associate this work with a Jira issue, or rename the branch to include one (e.g. user/${JIRA_PROJECT}-1234-short-description)."
fi

printf '{"continue": true, "suppressOutput": false, "systemMessage": %s}' \
  "$(echo "$msg" | jq -Rs .)"
