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

Sprint state comes from the issue's sprint field, not from a board endpoint.
This tool surface has no board or sprint route. Read every sprint fact
through JQL. Make every write through `editJiraIssue`.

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

Resolve the sprint field for the project:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

- **Exit 0:** use the returned `field_id`.
- **Exit 1:** discover it and record it. See "Discovering the sprint field"
  in `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`.

Do not call a board or sprint REST endpoint. This tool surface has none.
`mcp__claude_ai_Atlassian__fetch` takes an ARI, not a path. Read the sprint
from the issue instead.

Find the active sprint with `searchJiraIssuesUsingJql`, passing the resolved
sprint field id in `fields`. JQL carries the same default field set as
`getJiraIssue`: without `fields` the matched issues come back with no sprint
array to read.

```jql
project = {project} AND sprint in openSprints()
```

Each sprint field value is an array of sprint objects: `id`, `name`,
`state`, `boardId`, `startDate`, `endDate`. The active sprint is the entry
with `state == "active"`. Filter on `state`. Never take the first or last
element, because a carried-over issue holds several entries.

If the query returns nothing, the project has no open sprint. Say so and
stop. Do not create one.

### Step 2 — Check Current Membership

Call `mcp__claude_ai_Atlassian__getJiraIssue` with `fields` naming the
sprint field id resolved in Step 1 — a default call omits every custom field,
so the sprint array would be absent and the issue would read as being in no
sprint. Read the sprint field and filter its entries for `state == "active"`.
Display current state: "PROJ-1234 is currently in [Sprint X / no sprint]."

### Step 3 — Add to Sprint

If `--remove` is not set and the issue is not in the active sprint:

Draft: "Will add PROJ-1234 to Sprint 12 (ends 2026-05-07)."
Confirm, then write the sprint id to the resolved field with
`mcp__claude_ai_Atlassian__editJiraIssue`:

```json
{ "fields": { "<sprint field id>": 18155 } }
```

Send the sprint id as a bare integer. If Jira rejects it with a type error,
retry once as `{"id": 18155}`. Both forms exist across Jira Cloud versions.
This is the only permitted retry.

### Step 4 — Remove from Sprint

If `--remove` is set:

Draft: "Will remove PROJ-1234 from Sprint 12."
Confirm, then set the sprint field to `null`:

```json
{ "fields": { "<sprint field id>": null } }
```

This moves the issue back to the backlog and leaves its status unchanged.
Use `null`, not `[]`. Some Jira configurations reject an empty array. `null`
clears the field.

### When the Sprint Field Is Not Writable

Both writes above need the sprint field to be editable through the
issue-edit API. Company-managed projects allow this. Team-managed projects
(`simplified: true` on the project object) often expose the sprint field as
read-only. Only the Agile endpoint can move an issue there, and this tool
surface cannot reach it.

If `editJiraIssue` rejects the sprint field, stop. Report that the project's
sprint field is not writable this way. Tell the user to move the issue on
the board. Do not skip the write silently. Do not substitute another
field.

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

`points-field get` never writes, so the capacity check adds no self-heal
write of its own; that write belongs to jira-quality and jira-create. This
skill does write the sprint field in Steps 3 and 4, and records the sprint
field id on a Step 1 cache miss.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Sprint hygiene,
  WIP limits, capacity rules
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract, and how to discover the sprint field on a cache miss
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 5
