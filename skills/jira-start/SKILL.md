---
name: jira-start
description: >
  This skill should be used when the user asks to "start working on PROJ-XXXX",
  "kick off this issue", "begin work on a Jira issue", "start PROJ-XXXX", or
  "set up my branch for this ticket". Orchestrates the full work-kickoff
  workflow: issue quality check, sprint placement, transition to In Progress,
  and branch naming guidance — all in one command.
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read"]
---

# Jira Start Work

Orchestrates the complete work-kickoff sequence for a Jira issue. Combines
quality checking, sprint placement, and state transition into a single flow.
Draft all Jira writes and confirm with the user before executing.

## Invocation

```
/jira-workflow:jira-start PROJ-1234
```

If no issue key is provided, extract it from the current branch name using
`git branch --show-current`. If the branch has no project key, use the
`jira-find` skill to locate or create the relevant issue first.

## Workflow

Execute these steps in order, pausing to show a draft summary before any
Jira write.

### Step 1 — Load Issue

Call `mcp__claude_ai_Atlassian__getJiraIssue` with the issue key. Extract:
- Summary, description, assignee, story points (customfield_10016 or
  customfield_10028 depending on project), epic link, current status,
  sprint field.

### Step 2 — Quality Check

Invoke the `jira-quality-checker` agent with the issue data. The agent
evaluates all four DoR criteria and returns a structured gap report.

Read the agile stance from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present):

- `textbook`: If any DoR gap is flagged, block the workflow. Offer to fix
  each gap before proceeding. Do not transition until all gaps are resolved.
- `pragmatic`: Show gap report as a warning. Offer to fix gaps. Proceed
  if user confirms.
- `structural`: Show gap report. Offer to fix description/format gaps only.
  Proceed regardless of sprint or process gaps.

### Step 3 — Sprint Check

Query the active sprint via:
```
GET /rest/agile/1.0/board?projectKeyOrId={jira_project}
```
then:
```
GET /rest/agile/1.0/board/{boardId}/sprint?state=active
```
using `mcp__claude_ai_Atlassian__fetch`.

Check whether the issue is in the active sprint by inspecting its `sprint`
field. If it is not:

1. Read `sprint_auto_add` from settings.
2. If `false` (default): show a picker asking the user whether to add the
   issue to the active sprint now.
3. If `true`: add silently via
   `POST /rest/agile/1.0/sprint/{sprintId}/issue` with `{"issues": ["PROJ-1234"]}`.

### Step 4 — Transition to In Progress

Call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to get valid
transitions. Select the transition whose name matches "In Progress" (case-
insensitive).

Present a one-line draft: "Will transition PROJ-1234 → In Progress."
Confirm before calling `mcp__claude_ai_Atlassian__transitionJiraIssue`.

### Step 5 — Branch Naming

If the user is not already on a branch for this issue, recommend:
```
git checkout -b {user_prefix}/{PROJ-KEY}-<short-description>
```
where `{user_prefix}` comes from `user_prefix` in `.jira-workflow.local.json`
(omit the prefix segment if not set), and `<short-description>` is a 2–4
word kebab-case slug derived from the issue summary.

### Step 6 — Summary

Print a completion summary:
```
✓ Quality: [pass / N gaps fixed / N gaps outstanding]
✓ Sprint: [added to Sprint X / already in sprint]
✓ Status: Backlog → In Progress
✓ Branch: {user_prefix}/{PROJ-KEY}-short-description
```

## Configuration

Read from `.jira-workflow.json` (committed, shared) and
`.jira-workflow.local.json` (gitignored, per-user overrides) at the
project root. Local values override shared ones.

| Key              | Default      | Effect                                       |
|------------------|--------------|----------------------------------------------|
| `jira_project`   | required     | Project key prefix (e.g. `MYPROJ`, `ACME`)   |
| `agile_stance`   | `pragmatic`  | Controls quality gate strictness             |
| `sprint_auto_add`| `false`      | Skip sprint-add confirmation when true       |
| `user_prefix`    | `""`         | Branch name prefix (local only, e.g. `jsmith`) |

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene rules
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  branch naming convention, commit trailer format
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing rules
