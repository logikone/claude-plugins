#!/bin/bash
# Ambient Jira context monitor.
# Runs on every UserPromptSubmit. Gathers git state and injects a compact
# context block so Claude can use its judgment about when to suggest a
# Jira issue association. Never blocks — always exits 0.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

[ -f "${TMPDIR:-/tmp}/jira-skip-session" ] && exit 0

branch=$(git branch --show-current 2>/dev/null || echo "")

# Skip excluded branches
jw_branch_excluded "$branch" && exit 0

key_pattern="${JIRA_PROJECT}-[0-9]+"

issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")

commit_keys=$(
  git log origin/main..HEAD --format="%B" 2>/dev/null \
    | grep -oE "Jira-Issue:[[:space:]]*${key_pattern}" \
    | grep -oE "$key_pattern" \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

modified=$(git diff --name-only HEAD 2>/dev/null | head -5 | tr '\n' ' ' | sed 's/ $//' || echo "")

if [ -n "$issue_in_branch" ]; then
  jira_status="${JIRA_PROJECT} key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="${JIRA_PROJECT} keys in commits: ${commit_keys}"
else
  jira_status="No ${JIRA_PROJECT} key detected"
fi

context=$(cat <<EOF
[Jira context — secondary check, address the user's request first]
Branch: ${branch:-none} | ${jira_status}
Modified files: ${modified:-none}

Use your judgment: if meaningful work is clearly in progress (not a trivial
or very early exchange) AND no Jira issue is yet associated, offer to help
after addressing the user's primary request. When you do, use AskUserQuestion
with these options:
  - Find or create using current context
  - I have the key (they type ${JIRA_PROJECT}-XXXX)
  - Skip for now (write to \$TMPDIR/jira-skip-session)
  + Other / free-text (automatic — user types a description to search by)
If a ${JIRA_PROJECT} key is already known, note it passively and do not ask again.
EOF
)

printf '{"continue": true, "suppressOutput": true, "systemMessage": %s}' \
  "$(echo "$context" | jq -Rs .)"
