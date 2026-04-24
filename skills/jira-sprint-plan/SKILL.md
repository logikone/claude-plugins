---
name: jira-sprint-plan
description: >
  This skill should be used when the user asks to "run sprint planning",
  "plan the next sprint", "what should go in the sprint", "help me fill
  the sprint", "sprint planning", "groom the sprint backlog",
  or "what issues should we pull in next sprint". Facilitates a sprint
  planning ceremony: reviews the backlog, scores and ranks issues,
  recommends a sprint load, and moves selected issues into the sprint.
version: 0.1.0
argument-hint: "[--capacity N] [--sprint-name name]"
allowed-tools: ["Read"]
---

# Jira Sprint Planning

Facilitates sprint planning: surfaces ready backlog
issues, scores them, recommends a sprint load based on capacity, and moves
the confirmed set into the next sprint. All Jira writes are drafted first.

## Invocation

```
/jira-workflow:jira-sprint-plan
/jira-workflow:jira-sprint-plan --capacity 34
/jira-workflow:jira-sprint-plan --sprint-name "Sprint 13"
```

Arguments:
- `--capacity N`: override team capacity in story points (Fibonacci)
- `--sprint-name "..."`: name for the new sprint if one needs to be created

## Workflow

### Step 1 — Assess Current Sprint State

If an active sprint exists, check its completion state. If it still has
open issues, warn: "Sprint X has N open issues. Are you planning the next
sprint early, or should those be closed first?"

### Step 2 — Fetch Backlog

Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present):
```jql
project = {jira_project}
AND status = Backlog
AND sprint is EMPTY
ORDER BY priority DESC, updated DESC
```

Fetch up to 50 issues. For each, note: summary, type, story points, epic
link, DoR status.

### Step 3 — DoR Filter

For each backlog issue, run a quick DoR check (no agent needed — inline):
- Has non-empty description?
- Has story points?
- Has epic link?
- Has assignee?

Mark issues as Ready / Not Ready. Issues marked Not Ready are excluded from
sprint recommendations unless the user overrides.

Apply `agile_stance`:
- `textbook`: Only Ready issues are eligible
- `pragmatic`: All issues shown; Not Ready flagged with a warning
- `structural`: Enforce description quality; skip other DoR fields

### Step 4 — Estimate Capacity

If `--capacity` is not provided, use the 3-sprint rolling velocity:
```jql
project = {jira_project} AND sprint in closedSprints() ORDER BY sprint DESC
```
Average story points completed across the last 3 sprints. Apply 85%
capacity buffer: `recommended_capacity = avg_velocity × 0.85`.

Display: "3-sprint average velocity: X pts. Recommended capacity: Y pts."

### Step 5 — Build Sprint Recommendation

Select issues in priority order until capacity is filled. Group by epic.
Display the proposed sprint list as a draft table:

```
Proposed Sprint 13 (target: 34 pts)

  PROJ-1234  Fix payment processor routing       M (3)   In Progress  Epic: PROJ-800
  PROJ-1050  Case polling timeout investigation S (2)   Backlog      Epic: PROJ-800
  PROJ-1100  Add vendor notification support    L (5)   Backlog      Epic: PROJ-900
  ...
  Total: 32 pts (94% of capacity)
```

### Step 6 — Confirm and Adjust

Ask:
```
"Does this sprint plan look right?"

○  Looks good — add these to Sprint 13
○  Remove an issue
○  Add an issue from backlog
○  Change capacity and re-plan
```

Allow iterative adjustments before committing.

### Step 7 — Write Sprint

For each confirmed issue, call:
```
POST /rest/agile/1.0/sprint/{sprintId}/issue
{"issues": ["PROJ-1234", ...]}
```

Print a summary: "✓ N issues added to Sprint 13 (X pts total)."

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene, capacity rules, velocity definition
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing guide
