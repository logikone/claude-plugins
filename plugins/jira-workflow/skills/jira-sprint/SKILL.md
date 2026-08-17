---
name: jira-sprint
description: >
  This skill should be used when the user asks to "add this to the sprint",
  "remove PROJ-XXXX from the sprint", "move this issue to the active sprint",
  "put this ticket in the current sprint", "what sprint is PROJ-XXXX in",
  or "check sprint membership".
version: 0.1.0
argument-hint: "[project-key] [PROJ-KEY] [--remove]"
allowed-tools: ["Read"]
---

# Jira Sprint Management

Add or remove a Jira issue from a sprint. Check current sprint membership
and show the active sprint before writing.

## Invocation

```
/jira-workflow:jira-sprint PROJ-1234
/jira-workflow:jira-sprint PROJ-1234 --remove
```

## Workflow

### Step 1 — Find the Active Sprint

Resolve the target project: use a project key argument if one was given (reject if it
isn't in `jira_projects`), otherwise use `default_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present). If the resolved `default_project`
isn't in `jira_projects`, reject the same way. Fetch the board:
```
GET /rest/agile/1.0/board?projectKeyOrId={project}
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

### Step 5 — Check Sprint Capacity (textbook stance only)

If `agile_stance: textbook`, after adding the issue, fetch all issues in
the sprint and sum story points. If the total exceeds
(team_velocity × 0.85), warn: "Sprint may be overloaded. Current total:
X points."

**Resolving story points:** read `.jira-workflow.cache.json` (project
root), if it exists, and look up `story_points_field[<project>][<issue type>]` per
issue's type — a sprint can mix issue types with different fields. On a
cache hit, read `field_id` directly (map the id/value in `values` back to
the T-shirt label if `type: "option"`). On a cache miss, fall back to
checking `customfield_10016`, `customfield_10028`, or `story_points`.
This skill is read-only — it does not write newly-discovered fields back
to the cache; that self-heal happens in jira-quality or jira-create.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Sprint hygiene,
  WIP limits, capacity rules
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 5
