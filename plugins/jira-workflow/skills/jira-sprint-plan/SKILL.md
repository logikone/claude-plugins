---
name: jira-sprint-plan
description: >
  This skill should be used when the user asks to "run sprint planning",
  "plan the next sprint", "what should go in the sprint", "help me fill
  the sprint", "sprint planning", "groom the sprint backlog",
  or "what issues should we pull in next sprint".
version: 0.1.0
argument-hint: "[project-key] [--capacity N] [--sprint-name name]"
allowed-tools: ["Bash", "Read", "mcp__jira-workflow__issue_types"]
---

# Jira Sprint Planning

Run sprint planning. Surface ready backlog issues, score them, recommend a
sprint load based on capacity, and move the confirmed set into the next
sprint. Draft all Jira writes first.

## Invocation

```
/jira-workflow:jira-sprint-plan
/jira-workflow:jira-sprint-plan --capacity 34
/jira-workflow:jira-sprint-plan --sprint-name "Sprint 13"
```

Arguments:
- `--capacity N`: override team capacity in story points (Fibonacci)
- `--sprint-name "..."`: name for the new sprint if one needs to be created

## Workflow

### Step 1 — Check Current Sprint State

If an active sprint exists, check whether it still has open issues. If it does,
warn: "Sprint X has N open issues. Are you planning the next sprint early,
or should those be closed first?"

### Step 2 — Fetch Backlog

Resolve the target project. `resolve-project` returns the argument if one was
given, otherwise `default_project`. It exits 2 if the project is not in
`jira_projects`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```
```jql
project = {project}
AND status = Backlog
AND sprint is EMPTY
ORDER BY priority DESC, updated DESC
```

The filter is name-based on purpose. `statusCategory = "To Do"` would also
match a pre-acceptance gate (`Proposed`, `Triage`, `Intake`) and put unaccepted
requests in front of a sprint-planning session. If the project calls its
accepted backlog something else, change the status name here. See
`references/conventions.md`.

Fetch up to 50 issues. For each, note: summary, type, story points, epic
link, DoR status.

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

**Resolving story points:** the scale is per issue type. Resolve it per type,
not once for the sprint:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
```

Carry the result per type. Steps 3, 4, and 5 group by it. A type on `none`
needs no field and no points read. Resolve the field for every other type. A
sprint can mix issue types with different fields:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

On exit 0, read the issue's value at the returned `field_id`. If `type` is
`option`, map the id/value against `values` to get the T-shirt label. On exit
1, fall back to `customfield_10016`, `customfield_10028`, or `story_points`.

This skill is read-only, and `points-field get` never writes. The self-heal
write belongs to jira-quality and jira-create.

### Step 2b — Check Alignment

Show how each candidate ties to the Epics, Projects, and Programs above it.
Alignment is advice. It never blocks an issue, never removes one from a list, and
never changes the DoR check in Step 3.

Follow `$CLAUDE_PLUGIN_ROOT/references/alignment-fetch.md` for the candidates.
The project is the target project. The pile condition is the Step 2 condition,
`status = Backlog AND sprint is EMPTY`. The recipe fetches the pile again, with
the fields that the script needs. Keep the verdict of each issue from the merged
report for Step 5.

Stay quiet when alignment has nothing to say:

- When the project defines no issue type above Epic, add nothing about alignment
  to this plan. Do not mention that the check ran.
- When `require_epic_link` is `false` for the project, the project does not parent
  its issues. Step 3 reads the setting. Leave `orphan` out of the attention list.
  An `orphan` row shows no verdict, and the other verdicts stay.

Skip alignment when it cannot finish. Print one line,
"Alignment check skipped: <reason>", and go on to Step 3. The reasons are a
backlog of more than 300 issues, a Jira error, a missing connection, and a script
failure. Never stop the sprint plan for an alignment failure.

### Step 3 — Filter by DoR

Run a quick DoR check on each backlog issue (inline, no agent):
- Has a non-empty description?
- Has acceptance criteria?
- Has story points? — skip for any issue whose type resolved to `none` in
  Step 2. An issue with no points is not Not Ready for that reason alone.
- Has an epic link? — skip when the epic criterion is off:
  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get require_epic_link <project>
  ```
  On `false`, an issue with no epic is not Not Ready for that reason alone.
- Has an assignee?

Mark each issue Ready or Not Ready. Exclude Not Ready issues from sprint
recommendations unless the user overrides.

Read the stance, then apply it:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```

- `textbook`: only Ready issues are eligible
- `pragmatic`: show all issues; flag Not Ready ones with a warning
- `structural`: enforce description quality only; skip other DoR fields

### Step 4 — Estimate Capacity

If `--capacity` is not provided, use the 3-sprint rolling velocity.

First find the three latest closed sprints. This tool surface has no board
endpoint, so read them off the sprint field of recent issues. Resolve the
sprint field with `jw-cache.sh sprint-field get <project>`. When it misses,
discover it (see "Discovering the sprint field" in
`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`). Then query, bounded:
```jql
project = {project} AND sprint in closedSprints() ORDER BY updated DESC
```
Pass `maxResults: 20` and the sprint field id in `fields`. Collect the
entries with `state` `closed` from every returned sprint array. Merge
duplicates by `id`, sort by `completeDate` descending, and keep three. When
the query finds fewer than three, raise `maxResults` to 50 once. If it still
finds fewer than three, use those and say how many.

Then fetch each kept sprint's issues with `sprint = {sprint id}`. Build
`fields` the way Step 2 does, and add `resolution` and `status`.

Average the story points **completed** across those sprints. Use the
three-bucket split that `jira-sprint-review` Step 2 defines. Count only
issues in the Done category with a delivery resolution (`Done`, `Fixed`).
Descoped work (`Won't Do`, `Duplicate`, `Working as Intended`) leaves the
board without delivering points, so keep it out of the average. A velocity
inflated by descoped work becomes the capacity for every future sprint.

Apply an 85% capacity buffer:
`recommended_capacity = avg_velocity × 0.85`.

Display: "3-sprint average velocity: X pts. Recommended capacity: Y pts."

**No estimation.** An issue whose type resolved to `none` has no points to
sum. Do not substitute an issue count. A count is a different measure, and
presenting it as velocity misstates capacity.

- Every type on `none`: say "cannot compute velocity — this project does not
  estimate". Then offer options (b) and (c) of the cold start below: plan by
  team conversation, or re-invoke with `--capacity N`. Option (a) names points,
  so it does not apply.
- Some types on `none`: compute velocity from the estimated types only. State
  the exclusion next to the number, as in "velocity covers Story and Bug;
  Support is not estimated (N issues)". A velocity that omits part of the
  sprint without saying so reads as the whole sprint.

**Mixed scales.** Two estimated types can run different scales. Never add
across them. Group by scale and report one labeled total per group. See
"Totals Across Mixed Scales" in
`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`.

**Cold start (zero closed sprints).** Do not invent a velocity number. Say
"cannot compute 3-sprint velocity — no closed sprints found." Offer the
user three options:
- (a) accept a conservative starter (e.g. one M plus an S, ~5–8 pts per
  engineer for a 2-week sprint). Treat sprint 1 as a calibration sprint
- (b) plan by team conversation in the planning meeting
- (c) re-invoke with `--capacity N`

Mark any illustrative number as "not velocity-derived".

**Anomalous last sprint.** If the most recent sprint deviates more than
20% from the prior two-sprint average (PTO, outage, holiday), still anchor
on the 3-sprint rolling average. Call out the dip, state the anchor choice,
and recommend under-loading toward the lower band if the cause may persist.
Do not re-baseline to the dip.

### Step 5 — Build the Sprint Recommendation

Select issues in priority order until capacity is full. Group by epic.

Rules:
- Never recommend a Not Ready issue under `pragmatic` or `textbook` stance
  unless the user explicitly overrides it per issue.
- Flag any unpointed issue with `(?)` and require an estimate before
  commit.
- The `order` of an issue in the alignment report is a hint. Use it only to break
  a tie inside one priority tier. It never removes an issue and never adds one.

Display the proposed sprint as a draft table. When Step 2b ran, add the verdict
after the epic in each row. Step 2b checks Backlog issues only, so a row that it
did not check, such as an In Progress carryover, shows no verdict. Leave
the verdict out when Step 2b stayed quiet or skipped alignment:

```
Proposed Sprint 13 (target: 34 pts)

  PROJ-1234  Fix payment processor routing    M (3)   In Progress  Epic: PROJ-800
  PROJ-1050  Queue polling timeout            S (2)   Backlog      Epic: PROJ-800  aligned
  PROJ-1100  Add vendor notification support  L (5)   Backlog      Epic: PROJ-900  partial
  ...
  Total: 32 pts (94% of capacity)
```

**Required output sections** (include all four every time):

1. **Proposed sprint table** — key, summary, type, points, priority, epic,
   verdict (when Step 2b ran), assignee.
2. **Total** — points and percent of recommended capacity / avg velocity.
   One total per scale when the sprint mixes scales, each labeled. Types on
   `none` have no points column and no total. Report the issue count instead,
   labeled a count, not a capacity percentage.
3. **Rationale** — why the plan pulled each tier, why the cut stopped there,
   what the plan deliberately held back.
4. **Risks / call-outs** — assignee WIP overload and epic concentration.
   Include carryover risk if the plan loads the sprint above 100% of buffered
   capacity. Include P0 expansion risk if a P0 is in the sprint. When Step 2b
   ran, add the attention list. It holds every `stale`, `orphan`, `partial`,
   and `external` issue in the proposed sprint that Step 2b checked, each with
   its chain.

If the user pushes to overload the sprint (e.g. "pull in everything") or
include unpointed work, show the recommended view AND the override view.
Put them side by side. Do not comply silently. State the cost of the override
(carryover, fake commitments, eroded velocity signal).

### Step 6 — Confirm and Adjust

Ask:
```
"Does this sprint plan look right?"

○  Looks good — add these to Sprint 13
○  Remove an issue
○  Add an issue from backlog
○  Change capacity and re-plan
```

Allow iterative adjustments before committing.

### Step 7 — Write the Sprint

Resolve the sprint field and the target sprint id the way `jira-sprint`
Step 1 does. Run `sprint-field get <project>`, then `sprints active
<project>`. Query Jira only on a miss, and bound that query — see "Resolving
the active sprint" in `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`.

Then call `editJiraIssue` once per issue. Write
the sprint id to the resolved field:

```json
{ "fields": { "<sprint field id>": 18155 } }
```

**This skill moves one issue for each call.** The V1 connector has no bulk
sprint move, and no connector operation takes a REST path. The V2 connector's
`manageJiraSprint` operation can move many issues, and this skill does not use
it yet. N issues means N calls. Report progress as each call
lands, not after all of them. A failure halfway through then shows the user
which issues moved.

If a write fails, stop and report which issues are already in the sprint. Do
not retry the whole batch. A visible partial plan is better than a silent
half-application. `jira-sprint` documents the retry form and the
team-managed-project case.

Print a summary: "✓ N issues added to Sprint 13 (X pts total)."

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/alignment-fetch.md`** — the alignment fetch
  recipe that Step 2b follows
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene, capacity rules, velocity definition
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing guide
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 2
