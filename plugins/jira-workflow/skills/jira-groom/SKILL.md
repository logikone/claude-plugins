---
name: jira-groom
description: >
  This skill should be used when the user asks to "groom the backlog",
  "clean up the backlog", "fix issues missing descriptions", "which
  tickets need AC", "backlog health check", "find issues without story
  points", "prepare the backlog for sprint planning", or "audit issues".
version: 0.1.0
argument-hint: "[--epic PROJ-KEY] [--missing points|description|ac|assignee|epic] [--all]"
allowed-tools: ["Read"]
---

# Jira Backlog Grooming

Audits the backlog for quality gaps, surfaces issues that don't meet DoR
or INVEST criteria, and offers bulk fixes. All edits are drafted and confirmed
before writing.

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

Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Default query:
```jql
project = {jira_project}
AND status in (Backlog, "In Progress")
AND sprint is EMPTY
ORDER BY priority DESC, created DESC
```

Fetch up to 100 issues. Apply epic filter if `--epic` is set.

### Step 2 — Evaluate Each Issue

For each issue, check all DoR criteria and INVEST flags:

**DoR checks:**
- Non-empty description
- Acceptance criteria section present
- Story points set
- Epic linked
- Assignee set

Dependencies (the 6th DoR item) is checked manually — see jira-quality.

**INVEST checks (textbook stance only):**
- Too large: XL with no subtasks → suggest splitting
- Not testable: no AC → flag
- Not estimable: no points and description is vague → flag

### Step 3 — Generate Gap Report

Group issues by gap type. Display summary:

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

**Interactive mode**: Present one issue at a time with its current state.
Draft the fix, confirm, write to Jira, move to next.

**Bulk points**: For each issue missing points, display the summary and ask
for a T-shirt size. Accumulate all changes, show a summary, confirm once,
then batch-write via `editJiraIssue`.

**Bulk AC**: For each issue missing AC, read the description and draft
acceptance criteria based on the summary and description context. Show the
draft, allow editing, then confirm before writing.

### Step 5 — Re-evaluate

After bulk fixes, re-run the DoR check and display an updated readiness
percentage.

## INVEST Evaluation (textbook stance)

When `agile_stance: textbook`, apply full INVEST evaluation from
`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`. Flag any issue that
fails more than two INVEST criteria as a "needs refinement" issue requiring
a dedicated grooming session.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  INVEST criteria, sprint hygiene
- **`$CLAUDE_PLUGIN_ROOT/references/issue-templates.md`** — AC and description
  format for drafting fixes
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing for
  bulk estimation
