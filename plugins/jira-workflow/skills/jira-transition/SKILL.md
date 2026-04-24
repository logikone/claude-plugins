---
name: jira-transition
description: >
  This skill should be used when the user asks to "transition PROJ-XXXX to
  In Review", "move this issue to Done", "change the status of this ticket",
  "set PROJ-XXXX to In Progress", or "manually update the Jira status".
  Transitions a Jira issue to any valid workflow state.
version: 0.1.0
argument-hint: "[PROJ-KEY] [state]"
allowed-tools: ["Read"]
---

# Jira Manual Transition

Transitions a Jira issue to any valid workflow state. Use this for one-off
state changes outside the normal jira-start / jira-pr / jira-done flow.

## Invocation

```
/jira-workflow:jira-transition PROJ-1234 "In Review"
/jira-workflow:jira-transition PROJ-1234
```

If the target state is omitted, fetch available transitions and present
them as a picker.

## Workflow

### Step 1 — Get Available Transitions

Call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`. Display
current status and available next states.

If target state was provided, find the matching transition (case-insensitive).
If no match, show the picker.

### Step 2 — Confirm

Draft: "Will transition PROJ-1234: [current status] → [target status]."
Confirm before writing.

### Step 3 — Transition

Call `mcp__claude_ai_Atlassian__transitionJiraIssue` with the transition ID.

### Step 4 — Summary

Print: "✓ PROJ-1234: [old status] → [new status]"

## Valid States

Read `jira_project` from `.jira-workflow.json`. The default workflow states:

| State | Typical entry point |
|-------|---------------------|
| Backlog | Issue created; not yet in sprint |
| In Progress | Work started (`jira-start`) |
| In Review | PR opened (`jira-pr`) |
| Done | PR merged (`jira-done`) |

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names and
  expected transitions
