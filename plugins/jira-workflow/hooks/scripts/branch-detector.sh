#!/bin/bash
# Fires when Claude creates a new git branch.
# Extracts a project key from the branch name and suggests running jira-start.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

input=$(cat)
tool_name=$(echo "$input" | jq -r '.tool_name // ""')
tool_input_cmd=$(echo "$input" | jq -r '.tool_input.command // ""')
tool_output=$(jw_tool_output "$input")

[ "$tool_name" != "Bash" ] && exit 0

echo "$tool_input_cmd" | grep -qE 'git (checkout -b|switch -c|branch[[:space:]]+[^-])' || exit 0

# Git starts a failure line with "fatal:" or "error:". Match the line start, so
# a branch named fix/error-handling does not read as a failure.
echo "$tool_output" | grep -qE '^(fatal|error):' && exit 0

# checkout -b and switch -c move HEAD onto the new branch. git branch NAME only
# creates it and leaves HEAD where it was, so read that name from the command.
if echo "$tool_input_cmd" | grep -qE 'git (checkout -b|switch -c)'; then
  new_branch=$(git branch --show-current 2>/dev/null || echo "")
else
  new_branch=$(echo "$tool_input_cmd" \
    | sed -nE 's/.*git branch[[:space:]]+([^-[:space:]][^[:space:]]*).*/\1/p' \
    | head -1 | tr -d "'\"")
  # The first word after git branch is not always a name. A pipe or a redirect
  # (git branch | grep x) is not one, so announce only a branch that exists.
  git show-ref --verify --quiet "refs/heads/$new_branch" 2>/dev/null || exit 0
fi
[ -z "$new_branch" ] && exit 0

# Skip excluded branches
jw_branch_excluded "$new_branch" && exit 0

# Extract a project key from the branch name using any configured project's prefix
key_pattern="$(jw_key_pattern)"
issue_key=$(echo "$new_branch" | grep -oE "$key_pattern" | head -1 || echo "")

if [ -n "$issue_key" ]; then
  msg="Branch created: ${new_branch}. Jira issue ${issue_key} identified from branch name. Run /jira-workflow:jira-start ${issue_key} to verify quality, check sprint placement, and transition to In Progress."
else
  msg="Branch created: ${new_branch}. No Jira key found in branch name. Run /jira-workflow:jira-find to associate this work with a Jira issue, or rename the branch to include one (e.g. user/${JIRA_DEFAULT_PROJECT}-1234-short-description)."
fi

printf '{"continue": true, "suppressOutput": false, "systemMessage": %s}' \
  "$(echo "$msg" | jq -Rs .)"
