---
name: jira-sprint
description: >
  This skill should be used when the user asks to "add this to the sprint",
  "remove PROJ-XXXX from the sprint", "move this issue to the active sprint",
  "put this ticket in the current sprint", "what sprint is PROJ-XXXX in",
  or "check sprint membership".
version: 0.1.0
argument-hint: "[project-key] [PROJ-KEY] [--remove]"
allowed-tools: ["Bash", "Read"]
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

Resolve the target project — `resolve-project` returns the argument if one was
given, otherwise `default_project`, and exits 2 if the project is not in
`jira_projects`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Fetch the board:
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

**Resolving story points:** run this per issue type — a sprint can mix issue
types with different fields:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

On exit 0, read the issue's value at the returned `field_id`; if `type` is
`option`, map the id/value against `values` to get the T-shirt label. On exit
1, fall back to `customfield_10016`, `customfield_10028`, or `story_points`.

This skill is read-only, and `points-field get` never writes. The self-heal
write belongs to jira-quality and jira-create.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Sprint hygiene,
  WIP limits, capacity rules
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract, including why `get` is safe for a read-only skill
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 5
