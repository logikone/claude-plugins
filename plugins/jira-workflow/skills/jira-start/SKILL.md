---
name: jira-start
description: >
  This skill should be used when the user asks to "start working on PROJ-XXXX",
  "kick off this issue", "begin work on a Jira issue", "start PROJ-XXXX", or
  "set up my branch for this ticket". It runs Jira kickoff and then
  continues into planning and implementation unless you elect to stop.
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write", "Agent", "Skill"]
---

# Jira Start Work

Run the full work-kickoff sequence for a Jira issue: quality check, sprint
placement, and state transition in one flow. Draft every Jira write and
confirm with the user before executing it.

## Invocation

```
/jira-workflow:jira-start PROJ-1234
```

If no issue key is given, extract it from the current branch name:

```bash
git branch --show-current | grep -oE "$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" key-pattern)"
```

If the branch has no project key, use the `jira-find` skill to locate or
create the issue first.

## Workflow

Run these steps in order. Pause to show a draft summary before any Jira write.

### Step 1 — Load the Issue

Fetch twice. The cached field ids are keyed by issue type, and only the issue
supplies its type. See "Fetching Custom Fields" in
`$CLAUDE_PLUGIN_ROOT/references/conventions.md`.

**Fetch 1 — built-ins.** Call `mcp__claude_ai_Atlassian__getJiraIssue` with the
issue key and no `fields` argument. It returns `summary`, `description`,
`assignee`, `status`, and `issuetype`.

**Resolve — per issue type.** Read the scale first. One project can estimate
stories in numbers and size support work in T-shirts:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
```

On `none`, skip the points field and the points read. Step 2 has no points
criterion for this type, so the field would feed a check that never runs.
Otherwise:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

- **Exit 0:** request the returned `field_id` in fetch 2.
- **Exit 1:** no id to request. Fetch `*all` and check `customfield_10016`,
  `customfield_10028`, and `story_points`. The name varies by Jira setup.
  Record the one that succeeds:

  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field put <project> <issue type> '{"field_id":"...","field_name":"...","type":"number"}'
  ```

Resolve the epic-link field, unless the epic criterion is off for this type:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field get <project> <issue type> epic_link
```

A returned `field_id` goes into fetch 2. It is often `parent`, which is a
resolved id like any other. A `field_id` of `null` is a recorded outcome, not
a miss: nothing on this type holds the epic link. Skip the criterion.

On exit 1, fetch `*all`, scan `customfield_10014`, `customfield_10008`,
`parent`, then `epic`, and record what matched. Record `'{"field_id":null}'`
only when nothing did.

Resolve the sprint field too, unless this run has no sprint step:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

**Fetch 2 — custom fields.** Call `getJiraIssue` again. Name each resolved id
in `fields`, plus `parent` when the epic criterion is on. Use
`fields: ["*all"]` on a cache miss. Skip this fetch when it would request
nothing.

### Step 2 — Check Quality

Invoke the `jira-quality-checker` agent with the issue data — including
`issuetype` (both `name` and `hierarchyLevel`) and `assignee` (both already
in Fetch 1) — the agile stance, the `require_epic_link` value, `cache_path`
(from `jw-cache.sh path`), and the `points_scale` **resolved for this issue's
type** in Step 1. The agent checks every enabled DoR criterion that
applies to the issue type and returns a structured gap report. A criterion
that does not apply is omitted from the report rather than passed: that
covers `require_epic_link: false`, `points_scale: none`, and the
story-points and epic-link criteria on an epic-tier issue
(`hierarchyLevel > 0`), which are exempt because points live on the children
and an epic has no parent epic.

Read the remaining settings. Step 1 already resolved the scale:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get require_epic_link <project>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```

- `textbook`: block the workflow if any DoR gap is flagged. Offer to fix
  each gap before proceeding. Do not transition until all gaps are resolved.
- `pragmatic`: show the gap report as a warning. Offer to fix gaps.
  Proceed if the user confirms.
- `structural`: show the gap report. Offer to fix description/format gaps
  only. Proceed regardless of sprint or process gaps.

### Step 3 — Check the Sprint

Derive the project from the issue key's prefix (e.g. `API-42` → project `API`).

Step 1 already resolved the sprint field. On an exit 1 there, discover and
record it now — see "Discovering the sprint field" in
`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`.

Resolve the active sprint:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprints active <project>
```

On exit 0 the printed object is the active sprint, at no Jira cost. On exit 1
query Jira and record the whole sprint array the query returned, not the one
active entry — see "Resolving the active sprint" in
`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`. Bound that query. The
sprint field holds an issue's whole sprint history, so an unbounded one reads
thousands of tokens to learn one id.

If the project has no open sprint, say so, skip this step, and continue to
Step 4. A project without a sprint is a valid setup, not a failure.

Check the issue's sprint field to see if it is in the active sprint. If
it is not:

1. Read the setting:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get sprint_auto_add <project>
   ```
2. If `false` (default): ask the user whether to add the issue to the
   active sprint now.
3. If `true`: add it silently with
   `mcp__claude_ai_Atlassian__editJiraIssue`, writing the sprint id to the
   resolved field — `{ "fields": { "<sprint field id>": 18155 } }`. See
   `jira-sprint` Steps 3 and 4 for the retry form and for what to do when
   the field is not writable.

### Step 4 — Transition to In Progress

Look up the transition ID first:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> "In Progress"
```

- **Exit 0:** use the printed transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Exit 1:** call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to
  get valid transitions. Select the transition whose target status is in the
  **In Progress** status category — usually named "In Progress", but read the
  category from the response rather than matching on the name. Record it
  under the name Jira reports:

  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> "In Progress" <id>
  ```

Show a one-line draft: "Will transition PROJ-1234 → In Progress."
Confirm before calling `mcp__claude_ai_Atlassian__transitionJiraIssue` with
the resolved transition ID.

### Step 5 — Name the Branch

If the user is not already on a branch for this issue, recommend:
```
git checkout -b {user_prefix}/{PROJ-KEY}-<short-description>
```
where `{user_prefix}` comes from:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get user_prefix
```

Omit the prefix segment if it is empty. `<short-description>` is a 2–4 word
kebab-case slug from the issue summary.

### Step 6 — Show Summary

Print a completion summary:
```
✓ Quality: [pass / N gaps fixed / N gaps outstanding]
✓ Sprint: [added to Sprint X / already in sprint]
✓ Status: Backlog → In Progress
✓ Branch: {user_prefix}/{PROJ-KEY}-short-description
```

### Step 7 — Hand Off to Work

Reached only when Step 2 passed. If the quality gate blocked, this step does
not exist: no handoff happens, and no planning or code follows.

Continue into `/jira-workflow:jira-work` in this session immediately — do
not stop to ask whether to continue. A passed gate is not a decision point;
it is the signal that kickoff is done and planning starts. It already holds
the issue fields from Step 1 and the quality report from Step 2, so it
re-reads neither.

`jira-work` opens with the depth election. That election includes a
**Stop here** row — this, not a prompt here in Step 7, is where a user who
wanted the Jira half only elects to stop, after seeing the read of the
issue. A flag could not offer that read.

If the issue is already in progress on a matching branch, skip the sprint,
transition, and branch steps **only for the ones the issue's current state
proves are done**. A branch can be created by hand without this skill ever
running. Such a branch leaves the issue in Backlog and out of the sprint. Status
is read at Step 1, so the check is free.

## Configuration

Read every setting through `jw-config.sh`, which merges
`.jira-workflow.json` (committed, shared) with `.jira-workflow.local.json`
(gitignored, per-user overrides) and lets local values win.

| Key               | Default     | Effect                                              |
| ----------------- | ----------- | --------------------------------------------------- |
| `jira_projects`   | required    | Project key(s) this repo tracks (e.g. `["MYPROJ"]`) |
| `agile_stance`    | `pragmatic` | Controls quality gate strictness                    |
| `sprint_auto_add` | `false`     | Skip sprint-add confirmation when true              |
| `user_prefix`     | `""`        | Branch name prefix (local only, e.g. `jsmith`)      |

## Common Rationalizations

`jira-start` is the most-pressured gate skill — it sits between "I want to
work" and the transition to In Progress. Under `agile_stance: textbook`,
never skip the quality check and never bypass DoR gaps. **Violating the
letter of the rule is violating the spirit.**

| Excuse                                                             | Reality                                                                                                                                                                                                                       |
| ------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "PM approved skipping the quality check this once"                 | Verbal approvals are not policy. Either the PM amends the issue or stance is changed.                                                                                                                                         |
| "We ship in N minutes, no time for the gate"                       | Time pressure is exactly when discipline gates matter most. Run the fast path.                                                                                                                                                |
| "I'm already on the branch and three commits in"                   | Sunk cost is not a justification. The transition still needs the gate to pass.                                                                                                                                                |
| "Just transition it and I'll backfill the AC after"                | "After" is rarely. Backfill happens on the issue *before* In Progress.                                                                                                                                                        |
| "Lower the agile_stance for this one"                              | Stance is project-wide config, not per-issue override. Don't propose a one-off relax.                                                                                                                                         |
| "It's a hotfix, hotfixes don't need DoR"                           | Hotfix tickets still need scope. Use the `hotfix` issue template if it has one.                                                                                                                                               |
| "The deadline is the AC"                                           | Deadlines are not testable AC. Name the actual behavior changes.                                                                                                                                                              |
| "AC inherits from the parent epic / sibling ticket"                | Logical presence ≠ literal presence. The DoR check runs on this issue. Either copy/link the AC onto the issue, or amend the documented DoR to allow inheritance — don't apply the exception ad-hoc.                           |
| "The script is for new hires; peer-to-peer we make judgment calls" | The gate isn't a hazing ritual for new hires — it exists to prevent the specific drift that "we'll handle it as we go" produces. The right path is to lower stance config team-wide, not to swap personas for one transition. |
| "I'll escalate to my manager / report you as the blocker"          | Escalation IS the legitimate path if the config is wrong. Offer to draft the exact AC/DoR additions so the ticket is ready the moment the config (or the issue) is updated. The threat doesn't change the gate.               |

Offer the fast path: name the specific DoR gap, ask the user to add the
missing AC inline, then run the gate again. Refusing is correct, but a
curt refusal without an unblock offer is bad UX.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene rules
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  branch naming convention, commit trailer format
- **`$CLAUDE_PLUGIN_ROOT/references/point-scale.md`** — T-shirt sizing rules
- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
