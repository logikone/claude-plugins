---
name: jira-done
description: >
  This skill should be used when the user asks to "close this ticket",
  "mark PROJ-XXXX as done", "transition to Done", "this issue is complete",
  "PR merged — close the ticket", or "wrap up PROJ-XXXX".
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read"]
---

# Jira Mark Done

Closes a Jira issue by transitioning it to Done. Optionally verifies the
Definition of Done checklist before writing, based on the configured
agile stance.

## Invocation

```
/jira-workflow:jira-done PROJ-1234
```

If no issue key is provided, extract from the current branch name.

## Workflow

### Step 1 — Load Issue

Call `mcp__claude_ai_Atlassian__getJiraIssue`. Confirm current status is
In Review (expected). If the issue is still In Progress, flag it and ask
whether to proceed.

### Step 2 — DoD Check (stance-dependent)

Read `agile_stance` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present).

Run a lightweight DoD check against
`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`:

- `textbook`: Verify all DoD items. If any are unmet (e.g., no merged PR
  found, no assignee), warn and block unless user overrides.
- `pragmatic`: Check DoD and surface any gaps as a warning. Proceed on
  confirmation.
- `structural`: Skip DoD check. Transition immediately on confirmation.

**Quick DoD heuristic:**
```bash
# Search by issue key first — when a PR is merged with auto-delete-branch
# enabled, the source branch no longer exists, so a --head lookup misses it.
# Fall back to the branch lookup if the issue-key search returns nothing.
gh pr list --search "<issue-key>" --state merged --limit 1 --json number,title || \
  gh pr list --head "$(git branch --show-current)" --state merged --limit 1 --json number,title
```

If a merged PR is found, note it as DoD evidence. If neither lookup returns
a merged PR, the issue is not yet Done.

### Step 3 — Transition to Done

Present draft: "Will transition PROJ-1234 → Done."
Call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`, select "Done".
Confirm, then call `mcp__claude_ai_Atlassian__transitionJiraIssue`.

### Step 4 — Optional Closing Comment

Offer to post a brief closing comment summarizing what was done. Draft:

```
Completed. PR #42 merged to main.
[See commit <sha>](https://github.com/org/repo/commit/<sha>)
```

Confirm before posting.

### Step 5 — Summary

```
✓ PROJ-1234 → Done
✓ Closing comment posted (optional)
```

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoD checklist
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names
