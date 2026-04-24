#!/bin/bash
# Ambient Jira context monitor.
# Runs on every UserPromptSubmit. Gathers git state and injects a compact
# context block so Claude can use its judgment about when to suggest a
# Jira issue association. Never blocks — always exits 0.
set -euo pipefail

# Respect session-level skip flag written when user selects "Skip for now"
[ -f "${TMPDIR:-/tmp}/jira-skip-session" ] && exit 0

# Gather signals
branch=$(git branch --show-current 2>/dev/null || echo "")

# Extract DEMO key from branch name (most reliable signal)
demo_in_branch=$(echo "$branch" | grep -oE 'DEMO-[0-9]+' | head -1 || echo "")

# Extract Jira-Issue trailers from commit bodies on this branch only
# Uses origin/main..HEAD so we never bleed in commits from other branches
commit_keys=$(
  git log origin/main..HEAD --format="%B" 2>/dev/null \
    | grep -oE 'Jira-Issue:[[:space:]]*DEMO-[0-9]+' \
    | grep -oE 'DEMO-[0-9]+' \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

# Top 5 modified files (gives domain context when no DEMO key is present)
modified=$(git diff --name-only HEAD 2>/dev/null | head -5 | tr '\n' ' ' | sed 's/ $//' || echo "")

# Build compact status line
if [ -n "$demo_in_branch" ]; then
  jira_status="DEMO key in branch: ${demo_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="DEMO keys in commits: ${commit_keys}"
else
  jira_status="No DEMO key detected"
fi

# Compose the injected context block
context=$(cat <<EOF
[Jira context — secondary check, address the user's request first]
Branch: ${branch:-none} | ${jira_status}
Modified files: ${modified:-none}

Use your judgment: if meaningful work is clearly in progress (not a trivial
or very early exchange) AND no Jira issue is yet associated, offer to help
after addressing the user's primary request. When you do, use AskUserQuestion
with these options:
  - Find or create using current context
  - I have the key (they type PROJ-XXXX)
  - Skip for now (write to \$TMPDIR/jira-skip-session)
  + Other / free-text (automatic — user types a description to search by)
If a DEMO key is already known, note it passively and do not ask again.
EOF
)

printf '{"continue": true, "suppressOutput": true, "systemMessage": %s}' \
  "$(echo "$context" | jq -Rs .)"
