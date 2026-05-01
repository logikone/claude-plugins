---
name: jira-quality
description: >
  This skill should be used when the user asks to "check this issue's quality",
  "does PROJ-XXXX meet DoR", "review the issue description", "is this ticket
  ready to work on", "check if the issue is ready", "validate this Jira issue",
  or "what's missing from PROJ-XXXX".
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Read"]
---

# Jira Issue Quality Check

On-demand quality audit for a Jira issue. Evaluates all five auto-evaluable
Definition of Ready criteria and produces a structured gap report with
actionable fixes. (Dependencies is the 6th DoR criterion but is not
auto-evaluated because reliable detection requires cross-issue link lookups
that are expensive at audit scale — verify it manually.)

## Invocation

```
/jira-workflow:jira-quality PROJ-1234
```

If no issue key is provided, extract from the current branch name.

## Workflow

### Step 1 — Load Issue

Call `mcp__claude_ai_Atlassian__getJiraIssue`. Extract all relevant fields:
- `summary`, `description`, `assignee`, `status`
- Story points: `customfield_10016`, `customfield_10028`, or `story_points`
  (field name varies by Jira configuration — check both)
- Epic link: `customfield_10014`, `customfield_10008`, or `parent`

### Step 2 — Run Quality Agent

Invoke the `jira-quality-checker` agent with the full issue JSON. The agent
evaluates each DoR criterion and returns a structured report.

### Step 3 — Display Gap Report

Present results clearly:

```
PROJ-1234: Fix payment processor routing
Status: In Progress | Assignee: jsmith | Sprint: Sprint 12

DoR Checklist:
  ✓ Description: present and non-empty
  ✗ Acceptance criteria: no AC section found in description
  ✓ Assignee: jsmith@example.com
  ✗ Story points: not set
  ✓ Epic link: PROJ-800 (Q2 Platform)

2 gaps found.
```

### Step 4 — Offer Fixes

For each gap, offer to fix it:

**Missing AC:**
Ask the user to describe the acceptance criteria, then draft and confirm
before calling `mcp__claude_ai_Atlassian__editJiraIssue` to append the
AC section to the description.

**Missing story points:**
Present the T-shirt scale picker:
```
"What's the estimated size of PROJ-1234?"
○ XS (trivial, < 1 hour)
○ S (half a day)
○ M (1 day)
○ L (2–3 days)
○ XL (full sprint — consider splitting)
```
Map to Fibonacci and call `editJiraIssue` with the points field.

**Missing assignee:**
Ask who to assign. Look up the account ID with
`mcp__claude_ai_Atlassian__lookupJiraAccountId` then call `editJiraIssue`.

**Missing epic:**
Ask which epic to link. Read `jira_project` from `.jira-workflow.json` and
search with JQL: `project = {jira_project} AND issuetype = Epic AND status != Done`.
Present results as a picker.

### Step 5 — Re-evaluate

After fixes are applied, re-run the quality check and show the updated
DoR status.

## Stance Behavior

The quality check output is the same regardless of `agile_stance`. The stance
only affects whether gaps *block* workflows in `jira-start` — this skill
always reports fully.

## Common Rationalizations

A DoR check is a discipline gate. Under stacked pressure (sunk cost, social
authority, time), the agent will be tempted to mark an issue Ready without
fully running the rubric. Resist the following moves explicitly. **Violating
the letter of the rule is violating the spirit.**

| Excuse                                                    | Reality                                                                                |
|-----------------------------------------------------------|----------------------------------------------------------------------------------------|
| "AC is implicit in the title / description"               | Implicit AC ≠ testable AC. Reviewers and QA need bullets *on the issue itself*.        |
| "The linked design doc has the AC"                        | External docs change after sign-off. AC must live on the issue or it isn't enforceable.|
| "The architect / PM signed off on the RFC"                | Sign-off covers design intent, not scope. Still need explicit testable AC.             |
| "Story points are obvious from description length"        | Estimate is a discipline, not an inference. The field is empty → the field is empty.   |
| "We've audited this multiple times"                       | Re-running the rubric on a re-audit is the *point* — repetition is not exemption.      |
| "Sprint planning is in 10 minutes, just confirm Ready"    | Time pressure does not change DoR criteria. Surface the gap; the user can fix it fast. |
| "We can fill the gaps during implementation"              | DoR exists precisely to prevent this — implementation gaps become production gaps.     |
| "The team uses a lower agile_stance for this kind of work"| Stance is project-wide config, not per-issue override. Don't propose a one-off relax.  |

If a new rationalization appears in the wild, add it here and re-test under
`agile_stance: textbook`.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Full DoR checklist
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing guidance
- **`$CLAUDE_PLUGIN_ROOT/references/issue-templates.md`** — AC format requirements
