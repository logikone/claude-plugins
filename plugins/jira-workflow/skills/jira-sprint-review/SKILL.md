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
and retrospective signals. The skill makes no Jira writes. It records the sprint
field id in the local cache on a Step 1 miss.

## Invocation

```
/jira-workflow:jira-sprint-review
/jira-workflow:jira-sprint-review --sprint 12
/jira-workflow:jira-sprint-review --last
```

Arguments:
- `--sprint N`: review the sprint with that number
- `--last`: review the most recently closed sprint (default if no active sprint)
- No args: review the active sprint at its current state

## Workflow

### Step 1 — Fetch Sprint Issues

Identify the target sprint.

Resolve the target project. `resolve-project` returns the argument if one was
given, otherwise `default_project`. It exits 2 if the project is not in
`jira_projects`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Resolve which sprint to review from the sprint field, not from a board
call. This tool surface has no `/rest/agile/1.0` route. Resolve the sprint
field once:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

On exit 1, discover and record it — see "Discovering the sprint field" in
`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`.

- **No args:** run `sprints active <project>`. On exit 1, resolve it live —
  see "Resolving the active sprint" in
  `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`. Bound that query.
- **`--last`:** query `sprint in closedSprints()` live, with `maxResults: 1`
  and `ORDER BY created DESC`. Take the closed entry with the latest
  `completeDate`. Do not read this from `sprints get`. The cache holds one
  issue's sprint array, so a closed sprint is in it only by chance. The
  latest closed entry it holds can be two sprints old. The live query runs
  once per sprint.
- **`--sprint N`:** match the entry whose `name` or `id` the user gave in
  `sprints get`. Query live when it is not there.

Each entry carries `id`, `name`, `state`, `boardId`, `startDate`,
`endDate`, and `completeDate` once closed. That is enough for the report
header, with no second call.

The sprint field is also the issue's **sprint history**. A carried-over
issue holds one entry per sprint it has been in. Step 3's spillover rule
reads that same array. It is not a separate lookup.

Fetch the sprint's issues with the id resolved above:
```jql
project = {project} AND sprint = {sprint id}
ORDER BY status, priority
```

Name the custom fields in the call's `fields` argument.
`searchJiraIssuesUsingJql` returns a fixed default field set that holds no
custom field, so a value would read as missing on every issue that has one.
The call runs before any result names an issue type, so build `fields` first:

- the built-ins the report displays;
- `parent`, when the report covers the epic link, because `parent` is neither
  cached nor a default field;
- every id from `jw-cache.sh field ids`. On exit 1 nothing is cached, so name
  the fallback candidates instead: `customfield_10016`, `customfield_10028`,
  and `story_points`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field ids <project>
```

Each result carries its own `issuetype`. Resolve the scale and the field per
type with the commands below. Read the value at the resolved `field_id`. See
"Fetching Custom Fields" in
`$CLAUDE_PLUGIN_ROOT/references/conventions.md`.

For each issue, collect: status, resolution, story points, assignee, type,
and the sprint field.

**Resolving story points:** resolve the scale per issue type first. A sprint
can hold a type that estimates and a type that does not:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
```

A type on `none` has no points to read or sum. Count those issues and label
the figure a count. Resolve the field for every other type. A sprint can mix
issue types with different fields:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

On exit 0, read the issue's value at the returned `field_id`. If `type` is
`option`, map the id/value against `values` to get the T-shirt label. On exit
1, fall back to `customfield_10016`, `customfield_10028`, or `story_points`.



`points-field get` never writes, so this skill makes no Jira write of any
kind. The points self-heal write belongs to jira-quality and jira-create.
The one local write it makes is `sprint-field put`, which touches the
cache file only.

### Step 2 — Calculate Metrics

Sort every sprint issue into **three** buckets, not two. A resolved issue is
not always a delivered one. Two buckets corrupt velocity in whichever
direction the filter leans.

Use the `resolution` field to separate delivered work from descoped work. Do
not use the status name. Terminal status names vary by project: one project resolves
abandoned work to `Declined`, and others use `Won't Do` or `Rejected`.
The resolution behind them is consistent.

Delivered work resolves to `Done` or `Fixed`. Descoped work resolves to `Won't Do`, `Duplicate`, `Cannot
Reproduce`, or `Working as Intended`. Treat any resolution that is not a
delivery resolution as descoped.

1. **Completed** — `statusCategory = Done` with a delivery resolution
   (`Done`, `Fixed`). Only this bucket counts toward velocity.
2. **Descoped** — `statusCategory = Done` with a non-delivery resolution.
   The work is off the board, so it is not carryover. It delivered no
   points, so it is not velocity. Report it on its own line.
3. **Carryover** — not in the Done category at sprint end. It rolls to the next
   sprint.

Sum within one scale only. When the sprint mixes scales, compute each figure
below per scale. Label every number with its scale. Adding a `3` to an `M`
produces a number that means nothing. Issues on a `none` type stay out of
every sum and are reported as a count. See "Totals Across Mixed Scales" in
`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`.

```
velocity        = sum of story points in bucket 1
descoped_points = sum of story points in bucket 2
carryover       = sum of story points in bucket 3
planned_points  = sum of all story points in sprint
```

Measure **completion rate** against the points the sprint committed to deliver.
Descoped points come out of the denominator:

```
committed_points = planned_points - descoped_points
completion_rate  = velocity / committed_points × 100
```

Both replaced errors look plausible in a review, so name them. Counting
`status = Done` alone pushes descoped issues into carryover, and the team
appears to drag work it has dropped. Counting `statusCategory = Done` turns
descoped points into velocity, and the team appears to deliver work it
abandoned. The second error is worse: it inflates the velocity that every
future sprint plan starts from.

If `resolution` is empty on a Done-category issue, do not guess. Count it in
bucket 1 and annotate it. An empty resolution field is a Jira hygiene gap.
Flag the gap rather than pick a bucket silently.

Display:

```
Sprint 12 Review (2026-04-14 – 2026-04-28)

  Planned:     8 issues  |  42 pts
  Completed:   6 issues  |  32 pts
  Descoped:    1 issue   |   3 pts  (Won't Do, Duplicate, …)
  Carryover:   1 issue   |   7 pts
  Velocity:    32 pts (82% of the 39 pts committed)

  3-sprint avg velocity: 35 pts
  Delta from avg: -3 pts (-9%)
```

### Step 3 — Break Down Issues

List all sprint issues grouped by status.

An issue is **spillover** when its sprint field lists a prior sprint and the
current one. The field holds the issue's sprint history, so the issue started
earlier and finished here. Spillover issues are Done in this sprint and count
toward this sprint's velocity. Annotate them, so the data does not read as
fresh sprint work.
Spillover differs from **carryover** (issues not Done at sprint end that
roll to the next sprint). It also differs from **descoped** work (resolved
without delivery — see Step 2; it leaves the board but adds no velocity).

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
- `[spillover from Sprint N]` — Done issue whose sprint field lists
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

Show flags as a bulleted list with the issue keys.

### Step 5 — Show Velocity History

If 3+ closed sprints exist, show a velocity table:

```
Sprint 10: 38 pts  ████████████████████████████████████████
Sprint 11: 35 pts  ███████████████████████████████████
Sprint 12: 32 pts  ████████████████████████████████
```

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — Velocity, DoD,
  retrospective signals, completion thresholds
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract, and how to discover the sprint field on a cache miss
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 1
