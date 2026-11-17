---
name: jira-transition
description: >
  This skill should be used when the user asks to "transition PROJ-XXXX to
  In Review", "move this issue to another status", "change the status of this ticket",
  "set PROJ-XXXX to In Progress", or "manually update the Jira status".
version: 0.1.0
argument-hint: "[PROJ-KEY] [state]"
allowed-tools: ["Bash", "Read", "Write"]
---

# Jira Manual Transition

Read [host instructions](../../references/hosts.md) before running this workflow.

Transition a Jira issue to any valid workflow state. Use this for one-off
state changes outside the normal jira-start / jira-pr / jira-done flow.

## Invocation

```
/jira-workflow:jira-transition PROJ-1234 "In Review"
/jira-workflow:jira-transition PROJ-1234
```

If the user gives no target state, fetch the available transitions and show
them as a picker.

## Workflow

### Step 1 — Get Available Transitions

If the user gave a target state, look up the transition ID first:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> <target status>
```

- **Exit 0:** use the printed transition ID. Skip
  `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`) entirely.
- **Exit 1:** call `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`).
  Find the matching transition (case-insensitive). If no transition matches,
  show the picker. Record what you learned:

  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> <target status> <id>
  ```

If the user gave no target state, a cache lookup cannot help. Call
`listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) directly. Show the
current status and the available next states as the picker. Loop
`transition put` over every transition the call returned. A later targeted
call for this combination then hits the cache.

### Step 2 — Confirm

Draft: "Will transition PROJ-1234: [current status] → [target status]."
Confirm before writing.

### Step 3 — Transition

Call `transitionJiraIssue` with the resolved
transition ID (from cache or freshly fetched). Pass it as `transitionId`. V1 takes
`transition: {"id": ...}` instead.

If the transition reports `hasScreen: true`, or the write fails with
`Field ... is required`, follow the required-field procedure in
`$JW_ROOT/references/conventions.md` ("Transitions That Require
Fields"). Fetch the transition's fields with `expand: "transitions.fields"`.
Prompt for the allowed values. Retry the same transition ID with a `fields`
payload.

### Step 4 — Show Summary

Print: "✓ PROJ-1234: [old status] → [new status]"

## Valid States

The examples use these states. The project's workflow decides the real set.
Read it from the transition cache or `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`). Treat any
state absent from that list as nonexistent, not skipped:

| State                  | Typical entry point                    |
| ---------------------- | -------------------------------------- |
| Backlog                | Issue created; not yet in sprint       |
| In Progress            | Work started (`jira-start`)            |
| In Review *(optional)* | PR opened (`jira-pr`), where it exists |
| Done                   | PR merged (`jira-done`)                |

## Common Rationalizations

Manual transitions are convenient and dangerous. Skipping a workflow state
hides where the work was. Refuse transitions that bypass the
project's defined workflow.

| Excuse                                                    | Reality                                                                                                      |
| --------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| "Just force the transition, we'll fix the workflow later" | Forcing a transition rewrites history that audits depend on. Use the right path.                             |
| "It's only one state off"                                 | Workflow states exist for a reason. Skipping a review state skips the review.                                |
| "The product owner said it's fine"                        | PO discretion lives on the issue (comment or change request), not in the transition.                         |
| "I can't go through the proper steps right now"           | Surface the blocker. Do not bypass it. The proper transition skill (jira-pr/jira-done) exists.               |
| "We always skip this state on this project"               | If the team genuinely skips a state, change the project workflow. Do not normalize the skip through tooling. |
| "Move it back to Backlog so I can re-pick it up"          | Backwards transitions break velocity tracking. Use the correct rework path or comment why.                   |

When in doubt, prefer `jira-pr` (→ the review state, with PR link) or `jira-done`
(→ Done with DoD verification) over a manual transition. A manual
transition is an escape hatch, not a default.

## Reference Files

- **`$JW_ROOT/references/conventions.md`** — Example state names
  and expected transitions; the project's workflow overrides them
- **`$JW_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract for transition lookups and write-back
