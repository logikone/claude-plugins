---
name: jira-groom
description: >
  This skill should be used when the user asks to "groom the backlog",
  "clean up the backlog", "fix issues missing descriptions", "which
  tickets need AC", "backlog health check", "find issues without story
  points", "prepare the backlog for sprint planning", or "audit issues".
version: 0.1.0
argument-hint: "[project-key] [--epic PROJ-KEY] [--missing points|description|ac|assignee|epic] [--all]"
allowed-tools: ["Read", "Write", "Edit"]
---

# Jira Backlog Grooming

Audits the backlog for quality gaps. Surfaces issues that fail DoR or INVEST
criteria. Offers bulk fixes. Draft all edits and confirm before writing.

## Invocation

```
/jira-workflow:jira-groom
/jira-workflow:jira-groom --epic PROJ-800
/jira-workflow:jira-groom --missing points
/jira-workflow:jira-groom --all
```

Arguments:
- `--epic PROJ-XXXX`: scope to a specific epic
- `--missing points|description|ac|assignee|epic`: filter by gap type
- `--all`: include In Progress issues, not just Backlog

## Workflow

### Step 1 — Fetch Issues

Resolve the target project: use a project key argument if one was given (reject if it
isn't in `jira_projects`), otherwise use `default_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present). If the resolved `default_project`
isn't in `jira_projects`, reject the same way. Default query:
```jql
project = {project}
AND status in (Backlog, "In Progress")
AND sprint is EMPTY
ORDER BY priority DESC, created DESC
```

Fetch up to 100 issues. Apply the epic filter if `--epic` is set.

### Step 2 — Evaluate Each Issue

For each issue, check all DoR criteria and INVEST flags.

**DoR checks:**
- Description is not empty
- Acceptance criteria section present
- Story points set — resolve the field via `.jira-workflow.cache.json`
  (project root): look up `story_points_field[<project>][<issue type>]` for the
  project resolved above. On a cache hit, check `field_id` directly. On a cache
  miss, fall back to `customfield_10016`, `customfield_10028`, or `story_points`,
  and once one succeeds, write `{field_id, field_name, type, values}` into
  `.jira-workflow.cache.json` under `story_points_field[<project>][<issue type>]`
  (read-modify-write merge, update `cached_at`).
- Epic linked
- Assignee set

Check dependencies (the 6th DoR item) manually — see jira-quality.

**INVEST checks (textbook stance only):**
- Too large: XL with no subtasks. Suggest splitting.
- Not testable: no AC. Flag it.
- Not estimable: no points and a vague description. Flag it.

### Step 3 — Generate Gap Report

Group issues by gap type. Show this summary:

```
Backlog Grooming Report — 47 issues scanned

Missing AC:          12 issues
Missing points:       8 issues
Missing epic:         5 issues
Missing assignee:     3 issues
No description:       2 issues
Too large (XL):       1 issue

Ready for sprint:    19 issues (40%)
```

### Step 4 — Offer Bulk Fixes

Ask:
```
"What would you like to fix?"

○  Walk me through each gap (interactive)
○  Fix all missing points (I'll estimate them)
○  Fix all missing AC (I'll draft them)
○  Show me the full gap list first
```

**Interactive mode**: Show one issue at a time with its current state. Draft
the fix, confirm it, write to Jira, then move to the next issue.

**Bulk points**: For each issue missing points, show the summary and ask for
a T-shirt size. Collect all changes, show a summary, confirm once, then
batch-write with `editJiraIssue` using the story-points field resolved
per issue type above (the mapped option `id` for a `type: "option"`
field, the Fibonacci value for a `type: "number"` field).

**Bulk AC**: For each issue missing AC, read the description. Draft
acceptance criteria from the summary and description. Show the draft, allow
edits, then confirm before writing.

### Step 5 — Re-evaluate

After bulk fixes, re-run the DoR check. Show the updated readiness
percentage.

## INVEST Evaluation (textbook stance)

When `agile_stance: textbook`, apply full INVEST evaluation from
`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`. Flag any issue that
fails more than two INVEST criteria as "needs refinement" — it needs a
dedicated grooming session.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  INVEST criteria, sprint hygiene
- **`$CLAUDE_PLUGIN_ROOT/references/issue-templates.md`** — AC and description
  format for drafting fixes
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing for
  bulk estimation
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 2, self-healed on a cache miss
</content>
