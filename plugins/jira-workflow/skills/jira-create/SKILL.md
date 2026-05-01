---
name: jira-create
description: >
  This skill should be used when the user asks to "create a Jira issue",
  "make a new ticket", "open a ticket for this", "file a bug",
  "create a story for X", "I need a Jira issue for this work", or
  "write up a ticket".
version: 0.1.0
argument-hint: "[description] [--type Story|Bug|Task] [--epic PROJ-KEY]"
allowed-tools: ["Bash", "Read"]
---

# Jira Create Issue

Creates a well-structured Jira issue from a user prompt. Selects the
appropriate template (Story, Bug, Task, Epic), fills in all required fields,
drafts the issue for review, and writes to Jira only after the user confirms.

## Invocation

```
/jira-workflow:jira-create
/jira-workflow:jira-create "fix the delta processor handler routing"
/jira-workflow:jira-create --type Bug "nil pointer in handler"
```

Arguments:
- Optional free-text description of the work
- `--type Story|Bug|Task|Epic` (default: Story)
- `--epic PROJ-XXXX` to link to a parent epic

## Workflow

### Step 1 — Determine Issue Type

If `--type` is provided, use it. Otherwise infer from context:
- Keywords like "fix", "broken", "nil pointer", "error" → Bug
- Keywords like "investigate", "research", "spike" → Task
- Keywords like "feature", "add", "implement", "support" → Story
- Keywords like "initiative", "phase", "milestone" → Epic

If ambiguous, ask via picker before proceeding.

### Step 2 — Gather Context

Collect all available context to pre-fill the template:
- Current branch name and any project key in it
- Modified files (`git diff --name-only HEAD`)
- Recent commit messages on the branch

### Step 3 — Draft the Issue

Apply the correct template from
`$CLAUDE_PLUGIN_ROOT/references/issue-templates.md`.

**Story draft example:**
```
Type: Story
Project: {jira_project}
Summary: Fix payment processor routing for incoming events

Description:
As a platform operator,
I want the payment processor to correctly route incoming events,
so that downstream actions are triggered without manual intervention.

## Acceptance Criteria

1. Given a valid incoming event, when the processor receives it, then the
   downstream action is triggered within 30 seconds.
2. Given an invalid event payload, when the processor receives it, then
   the error is logged and the event is not retried.

## Notes
See services/payment-processor/ for relevant code.

Story Points: M
Epic: [needs linking]
Assignee: user@example.com
```

Apply Jira formatting: use plain prose with markdown-style structure
(`-` bullets, `**bold**`, `[text](url)` links, fenced code blocks). The
Atlassian MCP renders this correctly in Jira.

**Keep the draft tight.** Target a total body under 2000 characters. Cap
Acceptance Criteria at 3–5 items; pick the criteria that gate the work, not
every conceivable edge case. Additional edges belong in a grooming follow-up
or a sub-issue, not in the initial draft. The same brevity rule applies to
Notes — one short paragraph or a few bullets, not a discussion.

### Step 4 — Confirm

Display the full draft and ask:
```
"Ready to create this issue in Jira?"

○  Create it as shown
○  Edit the description first
○  Change the issue type
○  Cancel
```

If "Edit description first", accept free-text input and update the draft.

### Step 5 — Write to Jira

Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Call
`mcp__claude_ai_Atlassian__createJiraIssue` with:
- `project.key`: `jira_project` from config
- `issuetype.name`: Story / Bug / Task / Epic
- `summary`: from draft
- `description`: markdown-style prose body (per the formatting rules above)
- The project's story-points custom field (commonly `customfield_10016`,
  but project-specific — confirm with `getJiraIssueTypeMetaWithFields` if
  unknown): story points (T-shirt → Fibonacci map)
- `parent` or the project's epic-link custom field (commonly
  `customfield_10014`, but project-specific — confirm with
  `getJiraIssueTypeMetaWithFields` if unknown): epic link if provided

### Step 6 — Post-Creation

After the issue is created:

1. Print the new issue key and URL.
2. Offer to run `jira-start PROJ-XXXX` to begin work immediately.
3. If no epic was linked and `agile_stance: textbook`, warn that the issue
   needs an epic before it can enter a sprint.

## T-Shirt → Fibonacci Mapping

When writing story points to Jira, convert:

| T-Shirt | Fibonacci |
|---------|-----------|
| XS | 1 |
| S | 2 |
| M | 3 |
| L | 5 |
| XL | 8 |

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/issue-templates.md`** — Story, Bug, Task,
  Epic templates and Jira formatting rules
- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  INVEST criteria
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing guide
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Issue hierarchy,
  Jira formatting rules
