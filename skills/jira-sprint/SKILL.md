---
name: jira-sprint
description: >
  This skill should be used when the user asks to "add this to the sprint",
  "remove PROJ-XXXX from the sprint", "move this issue to the active sprint",
  "put this ticket in the current sprint", "what sprint is PROJ-XXXX in",
  or "check sprint membership". Manages sprint placement for individual issues.
version: 0.1.0
argument-hint: "[PROJ-KEY] [--remove]"
allowed-tools: ["Read"]
---

# Jira Sprint Management

Adds or removes a Jira issue from a sprint. Checks current sprint membership
and presents the active sprint before writing.

## Invocation

```
/jira-workflow:jira-sprint PROJ-1234
/jira-workflow:jira-sprint PROJ-1234 --remove
```

## Workflow

### Step 1 — Find Active Sprint

Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Fetch the board:
```
GET /rest/agile/1.0/board?projectKeyOrId={jira_project}
```

Then fetch the active sprint:
```
GET /rest/agile/1.0/board/{boardId}/sprint?state=active
```

Use `mcp__claude_ai_Atlassian__fetch` for both calls. Extract sprint ID,
name, and dates.

### Step 2 — Check Current Membership

Call `mcp__claude_ai_Atlassian__getJiraIssue` and check the sprint field.
Display current state: "PROJ-1234 is currently in [Sprint X / no sprint]."

### Step 3 — Add to Sprint

If `--remove` is not set and the issue is not in the active sprint:

Draft: "Will add PROJ-1234 to Sprint 12 (ends 2026-05-07)."
Confirm, then call:
```
POST /rest/agile/1.0/sprint/{sprintId}/issue
{"issues": ["PROJ-1234"]}
```
via `mcp__claude_ai_Atlassian__fetch`.

### Step 4 — Remove from Sprint

If `--remove` is set:

Draft: "Will remove PROJ-1234 from Sprint 12."
Confirm, then call:
```
POST /rest/agile/1.0/backlog/issue
{"issues": ["PROJ-1234"]}
```
This moves the issue back to the backlog without changing its status.

### Step 5 — Sprint Capacity Check (textbook stance only)

If `agile_stance: textbook`, after adding the issue, fetch all issues in
the sprint and sum story points. If total exceeds (team_velocity × 0.85),
warn: "Sprint may be overloaded. Current total: X points."

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Sprint hygiene,
  WIP limits, capacity rules
