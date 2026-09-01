---
name: jira-sprint-review
description: >
  This skill should be used when the user asks to "run the sprint review",
  "how did the sprint go", "sprint retrospective", "what did we complete
  this sprint", "sprint velocity", "summarize the current sprint", "what
  carried over", or "end of sprint report".
version: 0.1.0
argument-hint: "[project-key] [--sprint N | --last]"
allowed-tools: ["Bash", "Read"]
---

# Jira Sprint Review

Generate a sprint review: completed vs. planned issues, velocity, carryover,
and retrospective signals. Read-only. Makes no Jira writes.

## Invocation

```
/jira-workflow:jira-sprint-review
/jira-workflow:jira-sprint-review --sprint 12
/jira-workflow:jira-sprint-review --last
```

Arguments:
- `--sprint N`: review a specific sprint by number
- `--last`: review the most recently closed sprint (default if no active sprint)
- No args: review the active sprint at its current state

## Workflow

### Step 1 — Fetch Sprint Issues

Identify the target sprint.

Resolve the target project — `resolve-project` returns the argument if one was
given, otherwise `default_project`, and exits 2 if the project is not in
`jira_projects`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Fetch all issues:
```jql
project = {project} AND sprint = "Sprint 12"
ORDER BY status, priority
```

For each issue, collect: status, story points, assignee, type.

**Resolving story points:** run this per issue type — a sprint can mix issue
types with different fields:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

On exit 0, read the issue's value at the returned `field_id`; if `type` is
`option`, map the id/value against `values` to get the T-shirt label. On exit
1, fall back to `customfield_10016`, `customfield_10028`, or `story_points`.

This skill is read-only, and `points-field get` never writes. The self-heal
write belongs to jira-quality and jira-create.

### Step 2 — Calculate Metrics

**Completed** (reached Done):
```
velocity = sum of story points for issues with status = Done
```

**Planned** (all issues that entered the sprint):
```
planned_points = sum of all story points in sprint
```

**Completion rate:**
```
completion_rate = velocity / planned_points × 100
```

**Carryover:** issues not Done at sprint end. Count them and sum their points.

Display:

```
Sprint 12 Review (2026-04-14 – 2026-04-28)

  Planned:     8 issues  |  42 pts
  Completed:   6 issues  |  32 pts
  Carryover:   2 issues  |  10 pts
  Velocity:    32 pts (76% completion)

  3-sprint avg velocity: 35 pts
  Delta from avg: -3 pts (-9%)
```

### Step 3 — Break Down Issues

List all sprint issues grouped by status.

An issue is **spillover** when its `sprint_history` includes a prior
sprint and the current one — it started earlier and finished here.
Spillover issues are Done in this sprint and count toward this sprint's
velocity, but annotate them so the data is not read as fresh sprint work.
Spillover differs from **carryover** (issues not Done at sprint end that
roll to the next sprint).

```
Done (6):
  ✓ PROJ-1234  Fix payment processor routing  M (3)  jsmith
  ✓ PROJ-891   README fixes                  XS (1)  jsmith
  ✓ PROJ-1301  Backfill audit log             XL (8) rpatel  [spillover from Sprint 14]
  ...

Carryover (2):
  ⟳ PROJ-1050  Queue polling timeout         S (2)  jsmith  [no commits in sprint]
  ⟳ PROJ-1060  Vendor notification support   L (5)  jsmith  [partially complete]
```

Annotations:
- `[spillover from Sprint N]` — Done issue whose `sprint_history` lists
  Sprint N before the current sprint.
- `[no commits in sprint]` — carryover issue with zero commits during the
  sprint window.
- `[partially complete]` — carryover issue with non-zero commits but not Done.

### Step 4 — Flag Retrospective Signals

Check for these patterns from
`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`:

- **Overloaded sprint**: more than 2 carryover items, or completion below 75%
- **Velocity drop**: more than 20% below the 3-sprint average
- **Backward transitions**: any issue that went Done → In Progress
- **No-commit issues**: In Progress issues with zero commits — flag as
  possible scope creep or a blocking issue
- **Oversized stories**: any XL issue that did not complete — suggest
  splitting it

Show flags as a bulleted list with specific issue keys.

### Step 5 — Show Velocity History

If 3+ closed sprints exist, show a simple velocity table:

```
Sprint 10: 38 pts  ████████████████████████████████████████
Sprint 11: 35 pts  ███████████████████████████████████
Sprint 12: 32 pts  ████████████████████████████████
```

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Velocity, DoD,
  retrospective signals, completion thresholds
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract, including why `get` is safe for a read-only skill
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 1
