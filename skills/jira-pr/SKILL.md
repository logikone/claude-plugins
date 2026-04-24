---
name: jira-pr
description: >
  This skill should be used when the user asks to "mark this issue in review",
  "update Jira for my PR", "link my PR to the Jira issue", "transition to In
  Review", "I opened a PR for PROJ-XXXX", or "post the PR link to Jira".
  Transitions the associated issue to In Review and posts the PR URL as a
  comment on the Jira issue.
version: 0.1.0
argument-hint: "[PROJ-KEY] [PR-URL]"
allowed-tools: ["Bash", "Read"]
---

# Jira PR Opened

Handles the Jira side of opening a pull request: transitions the linked issue
to In Review and posts the PR URL as a Jira comment. Draft the changes and
confirm before writing.

## Invocation

```
/jira-workflow:jira-pr PROJ-1234
/jira-workflow:jira-pr PROJ-1234 https://github.com/org/repo/pull/42
```

If no issue key is provided, extract from the current branch name.
If no PR URL is provided, look up the open PR for the current branch:

```bash
gh pr view --json url --jq '.url' 2>/dev/null
```

If no PR is found, ask the user for the URL before proceeding.

## Workflow

### Step 1 — Resolve Issue and PR

Confirm the issue key and PR URL. Display both for verification before any
Jira writes.

### Step 2 — Transition to In Review

Call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to enumerate
valid transitions. Select the transition matching "In Review".

If the issue is already In Review or Done, display the current status and
ask whether to proceed.

Present draft: "Will transition PROJ-1234: In Progress → In Review."
Confirm before calling `mcp__claude_ai_Atlassian__transitionJiraIssue`.

### Step 3 — Post PR Comment

Draft the comment:

```
PR opened for review:
[#42 — <PR title>](<PR URL>)

Branch: {user_prefix}/{PROJ-KEY}-fix-handler-routing
```

Confirm before calling `mcp__claude_ai_Atlassian__addCommentToJiraIssue`.

Use Jira wiki markup: no markdown links (`[text](url)` format is valid
in newer Jira versions — use it, as the Atlassian MCP handles formatting).

### Step 4 — Summary

```
✓ PROJ-1234: In Progress → In Review
✓ Comment posted with PR #42 link
```

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  Jira comment formatting rules
