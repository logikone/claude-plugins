---
name: jira-sprint
description: >
  This skill should be used when the user asks to "add this to the sprint",
  "remove PROJ-XXXX from the sprint", "move this issue to the active sprint",
  "put this ticket in the current sprint", "what sprint is PROJ-XXXX in",
  or "check sprint membership".
version: 0.1.0
argument-hint: "[project-key] [PROJ-KEY] [--remove]"
allowed-tools: ["Bash", "Read", "mcp__jira-workflow__issue_brief"]
---

# Jira Sprint Management

Read [host instructions](../../references/hosts.md) before running this workflow.

Add or remove a Jira issue from a sprint. Check current sprint membership
and show the active sprint before writing.

Sprint state comes from the issue's sprint field, not from a board endpoint.
This tool surface has no board or sprint route. Use bounded JQL to find the project's active sprint. Make every write through `editJiraIssue`.

## Invocation

```
/jira-workflow:jira-sprint PROJ-1234
/jira-workflow:jira-sprint PROJ-1234 --remove
```

## Workflow

### Step 1 — Find the Active Sprint

Resolve the target project. `resolve-project` returns the argument when the
user gave one, and `default_project` otherwise. It exits 2 if the project is
not in `jira_projects`:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Resolve the sprint field for the project:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

- **Exit 0:** use the returned `field_id`.
- **Exit 1:** report the missing sprint role. Offer `/jira-workflow:jira-setup` and stop here before the sprint query.

Do not call a board or sprint REST endpoint: no connector operation takes a
REST path. Read the sprint from the issue instead. The V2 connector has board
and sprint operations that this skill does not use. See `$JW_ROOT/references/atlassian-connector.md`.

Resolve the active sprint:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprints active <project>
```

On exit 0, the printed object is the active sprint. On exit 1, query Jira and
record the result. See "Resolving the active sprint" in
`$JW_ROOT/references/helper-scripts.md`. Bound that query, and read
the `state == "active"` entry. Never take the first or last element of a
sprint array, because a carried-over issue holds several.

If the project has no open sprint, say so and stop. Do not create one.

### Step 2 — Check Current Membership

Use the issue key as `key` and set `description: "none"`.
Call `issue_brief`. If it returns an error, report the error to the user and stop; do not retry through a raw `getJiraIssue`. In Claude Code, `issue_brief` is deferred: load it with `ToolSearch` first. If `issue_brief` is still missing after the ToolSearch load, call `getJiraIssue` with `fields` set.
On V2, pass `fieldsByKeys: true` with the fallback call.
Pass the `Raw:` path to a script. Never read the file into the conversation.

If `Sprint:` reads `not fetched`, report it and stop. Offer `/jira-workflow:jira-setup`.
For each `Sprint:` line that ends with `[active]`, report “currently in Sprint X” with that sprint's name.
If no line ends with `[active]`, report that the issue is in no active sprint.
For a fallback read, request the sprint field ID from Step 1 and select entries with `state == "active"`.
If the ID is unknown, report it and stop.

### Step 3 — Add to Sprint

If `--remove` is not set and the issue is not in the active sprint:

Draft: "Will add PROJ-1234 to Sprint 12 (ends 2026-05-07)."
Confirm, then write the sprint id to the resolved field with
`editJiraIssue`:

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

Both writes above need the issue-edit API to accept edits to the sprint field.
Company-managed projects allow this. Team-managed projects (`simplified: true`
on the project object) often expose the sprint field as read-only. Only the
Agile endpoint can move an issue there, and this tool surface cannot reach it.

If `editJiraIssue` rejects the sprint field, stop. Report that the project's
sprint field is not writable this way. Tell the user to move the issue on
the board. Do not skip the write silently. Do not substitute another
field.

### Step 5 — Check Sprint Capacity (textbook stance only)

Read the stance. Skip this step under any other value:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```

Under `textbook`, after you add the issue, fetch the sprint's issues with
`sprint = {sprint id}`. Total their story points. Build `fields` as
`jira-sprint-plan` Step 2 does, and name every id from
`jw-cache.sh field ids <project>`.

**Resolve the scale per issue type first.** A sprint can mix issue types with
different scales:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
```

A type on `none` has no points. Count those issues and never sum them. Then
resolve the field for every other type:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

On exit 0, read the issue's value at the returned `field_id`. If `type` is
`option`, map the id/value against `values` to get the T-shirt label. On exit
1, fall back to `customfield_10016`, `customfield_10028`, or `story_points`.

Report one total per scale, each labeled. Never add across scales. See
"Totals Across Mixed Scales" in `$JW_ROOT/references/point-scale.md`.

The capacity is the 3-sprint average velocity × 0.85. Compute it as
`jira-sprint-plan` Step 4 does. Warn "Sprint may be overloaded. Current total:
X points." only when the sprint holds one scale and the velocity uses that
scale. Otherwise show the totals beside the capacity, and give no verdict. If
you cannot compute the velocity, say so and skip the comparison.

`points-field get` never writes, so the capacity check adds no self-heal
write of its own. That write belongs to jira-quality and jira-create. This
skill does write the sprint field in Steps 3 and 4. It also records the sprint
field id on a Step 1 cache miss.

## Reference Files

- **`$JW_ROOT/references/agile-practices.md`** — Sprint hygiene,
  WIP limits, capacity rules
- **`$JW_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract, and how to discover the sprint field on a cache miss
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 5
