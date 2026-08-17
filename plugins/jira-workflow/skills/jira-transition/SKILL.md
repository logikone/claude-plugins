---
name: jira-transition
description: >
  This skill should be used when the user asks to "transition PROJ-XXXX to
  In Review", "move this issue to Done", "change the status of this ticket",
  "set PROJ-XXXX to In Progress", or "manually update the Jira status".
version: 0.1.0
argument-hint: "[PROJ-KEY] [state]"
allowed-tools: ["Read", "Write"]
---

# Jira Manual Transition

Transition a Jira issue to any valid workflow state. Use this for one-off
state changes outside the normal jira-start / jira-pr / jira-done flow.

## Invocation

```
/jira-workflow:jira-transition PROJ-1234 "In Review"
/jira-workflow:jira-transition PROJ-1234
```

If the target state is omitted, fetch available transitions and show them
as a picker.

## Workflow

### Step 1 — Get Available Transitions

The issue key's prefix is its project (e.g. `API-42` → project `API`). If a target
state was given, look up the transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>][<target status>]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`.
  Find the matching transition (case-insensitive). If there is no match,
  show the picker. Write the newly-discovered project/issueType/fromStatus →
  toStatus:id mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.

If no target state was given, call
`mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` directly — a cache
lookup can't help when the target is unknown. Show the current status and
available next states as the picker. Write every transition learned
(the full project/issueType/fromStatus → toStatus:id set) into
`.jira-workflow.cache.json` the same way, so a later targeted call for
this combo hits the cache.

### Step 2 — Confirm

Draft: "Will transition PROJ-1234: [current status] → [target status]."
Confirm before writing.

### Step 3 — Transition

Call `mcp__claude_ai_Atlassian__transitionJiraIssue` with the resolved
transition ID (from cache or freshly fetched).

### Step 4 — Show Summary

Print: "✓ PROJ-1234: [old status] → [new status]"

## Valid States

Read `jira_project` from `.jira-workflow.json`. The default workflow states:

| State       | Typical entry point              |
| ----------- | -------------------------------- |
| Backlog     | Issue created; not yet in sprint |
| In Progress | Work started (`jira-start`)      |
| In Review   | PR opened (`jira-pr`)            |
| Done        | PR merged (`jira-done`)          |

## Common Rationalizations

Manual transitions are convenient and dangerous. Skipping a workflow state
hides where the work actually was. Refuse transitions that bypass the
project's defined workflow.

| Excuse                                                    | Reality                                                                                            |
| --------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| "Just force the transition, we'll fix the workflow later" | Forcing a transition rewrites history that audits depend on. Use the right path.                   |
| "It's only one state off"                                 | Workflow states exist for a reason. Skipping In Review skips the review.                           |
| "The product owner said it's fine"                        | PO discretion lives on the issue (comment or change request), not in the transition.               |
| "I can't go through the proper steps right now"           | Surface the blocker; don't bypass it. The proper transition skill (jira-pr/jira-done) exists.      |
| "We always skip this state on this project"               | If the team genuinely skips a state, change the project workflow — don't normalize it via tooling. |
| "Move it back to Backlog so I can re-pick it up"          | Backwards transitions break velocity tracking. Use the correct rework path or comment why.         |

When in doubt, prefer `jira-pr` (→ In Review with PR link) or `jira-done`
(→ Done with DoD verification) over a manual transition. A manual
transition is an escape hatch, not a default.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names and
  expected transitions
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  issue type/status; source of truth for targeted transition lookups
  before falling back to a live Jira call
