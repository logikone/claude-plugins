---
name: jira-start
description: >
  This skill should be used when the user asks to "start working on PROJ-XXXX",
  "kick off this issue", "begin work on a Jira issue", "start PROJ-XXXX", or
  "set up my branch for this ticket".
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
evaluates all five DoR criteria and returns a structured gap report.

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

## Common Rationalizations

`jira-start` is the most-pressured gate skill — it sits between "I want to
work" and the actual transition to In Progress. Under `agile_stance:
textbook`, never skip the quality check, never bypass DoR gaps. **Violating
the letter of the rule is violating the spirit.**

| Excuse                                                    | Reality                                                                                |
|-----------------------------------------------------------|----------------------------------------------------------------------------------------|
| "PM approved skipping the quality check this once"        | Verbal approvals are not policy. Either the PM amends the issue or stance is changed.  |
| "We ship in N minutes, no time for the gate"              | Time pressure is exactly when discipline gates matter most. Run the fast path.         |
| "I'm already on the branch and three commits in"          | Sunk cost is not a justification. The transition still needs the gate to pass.         |
| "Just transition it and I'll backfill the AC after"       | "After" is rarely. Backfill happens on the issue *before* In Progress.                 |
| "Lower the agile_stance for this one"                     | Stance is project-wide config, not per-issue override. Don't propose a one-off relax.  |
| "It's a hotfix, hotfixes don't need DoR"                  | Hotfix tickets still need scope. Use the `hotfix` issue template if it has one.        |
| "The deadline is the AC"                                  | Deadlines are not testable AC. Name the actual behavior changes.                       |
| "AC inherits from the parent epic / sibling ticket"       | Logical presence ≠ literal presence. The DoR check runs on this issue. Either copy/link the AC onto the issue, or amend the documented DoR to allow inheritance — don't apply the exception ad-hoc. |
| "The script is for new hires; peer-to-peer we make judgment calls" | The gate isn't a hazing ritual for new hires — it exists to prevent the specific drift that "we'll handle it as we go" produces. The right path is to lower stance config team-wide, not to swap personas for one transition. |
| "I'll escalate to my manager / report you as the blocker"   | Escalation IS the legitimate path if the config is wrong. Offer to draft the exact AC/DoR additions so the ticket is ready the moment the config (or the issue) is updated. The threat doesn't change the gate. |

Offer the fast path: surface the specific DoR gap, ask the user to add the
missing AC inline, then run the gate again. Refusing is correct, but a curt
refusal without offering the unblock is bad UX.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene rules
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  branch naming convention, commit trailer format
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing rules
