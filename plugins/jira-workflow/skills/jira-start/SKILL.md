---
name: jira-start
description: >
  This skill should be used when the user asks to "start working on PROJ-XXXX",
  "kick off this issue", "begin work on a Jira issue", "start PROJ-XXXX", or
  "set up my branch for this ticket". It runs Jira kickoff and then
  continues into planning and implementation unless you elect to stop.
  On an Epic or higher issue, it ranks child work and offers a leaf to start.
version: 0.1.0
argument-hint: "[issue-key] [--through merge]"
allowed-tools: ["Bash", "Read", "Write", "Skill", "mcp__jira-workflow__issue_types"]
---

# Jira Start Work

Read [host instructions](../../references/hosts.md) before running this workflow.

Run the full work-kickoff sequence for a Jira issue: quality check, sprint
placement, and state transition in one flow. Draft every Jira write and
confirm with the user before executing it.

## Invocation

```
/jira-workflow:jira-start PROJ-1234
```

If the user gives no issue key, extract it from the current branch name:

```bash
git branch --show-current | grep -oE "$(bash "${JW_ROOT}/scripts/jw-config.sh" key-pattern)"
```

If the branch has no project key, use the `jira-find` skill to locate or
create the issue first.

With `--through merge`, start at [Through merge](#through-merge) before Step 1. Otherwise, follow the workflow below.

## Workflow

Run these steps in order. Pause to show a draft summary before any Jira write.

### Step 1 — Load the Issue

Derive the project from the issue key's prefix (e.g. `API-42` → project
`API`). Fetch once. The `fields` array comes from the script, so it names every
cached field id, the sprint field included:

```bash
bash "${JW_ROOT}/scripts/jw-dor.sh" fields <project>
```

Call `getJiraIssue` with the issue key, that array as
`fields`, and `responseContentFormat: "markdown"`. The response holds
`summary`, `description`, `assignee`, `status`, `issuetype`, `parent`, and each
cached custom field. See "Running the DoR Check" in
`$JW_ROOT/references/conventions.md`.

Read `issuetype.hierarchyLevel` from the loaded issue. If the level is above 0, use **Container mode**.
If the level is missing and the type name is `Epic`, use **Container mode**.
For all other issues, continue to Step 2.

### Container mode

Run the Step 2 quality check on the saved container response. Use the recipe below to save the response without copying fields by hand.
Keep the description and acceptance criteria checks.
The DoR script omits story points and the epic link for this tier.
Apply the stance to the container transition. Show gaps and suggest fixes in chat.
The ranking stays available under every stance.

Skip Step 2b (alignment), Step 3 (sprint), Step 5 (branch), and Step 7 (handoff to `jira-work`).
Follow [the container triage recipe](../../references/container-triage.md).
It saves the Jira pages and runs `jw-rank.sh`. Show its Epic rankings and leaf groups in place of Step 6.

After the report, offer once to move the container to In Progress if Step 2 permits the transition
and the container still needs it. Show the draft from Step 4. Use Step 4 to apply it only after confirmation.
This transition is the only Jira write in container mode.

If the first child count is zero, print “No child issues” and offer only the eligible transition.
If Start now has entries, ask the user to pick a leaf or stop. Otherwise, end here.
A pick starts `jira-start` again at Step 1 with the leaf key and the normal leaf workflow.

### Step 2 — Check Quality

Write the issue to a file that holds only the fields the check reads. Then run
the script. It reads the stance, the scale for this issue type, and
`require_epic_link` itself. It omits a criterion that does not apply, rather
than passing it: the story-points and epic-link criteria on an epic-tier issue
(`hierarchyLevel > 0`), `points_scale: none`, and `require_epic_link: false`.

```bash
f="${TMPDIR:-/tmp}/jira-dor-<PROJ-KEY>.json"
cat > "$f" <<'JSON'
{"key":"<PROJ-KEY>","fields":{ ... }}
JSON
bash "${JW_ROOT}/scripts/jw-dor.sh" check "$f"
```

On the V2 connector, run `check --omitted-is-unset "$f"`: that connector omits a field that has no value, and
files a custom field under `customFields`. See "Custom fields" in `$JW_ROOT/references/atlassian-connector.md`.

Follow steps 3 to 5 of "Running the DoR Check" in `conventions.md`:

- When `fields` printed `["*all"]`, run `check --fetched all` at once. On exit
  3, fetch again with `fields: ["*all"]` and run `check --fetched all`.
- Review a gap that carries `second_opinion: true`. Accept it only under the
  rule there, and show the quoted lines.
- Record each entry in `discovered` in the cache.

Read `overall` and `agile_stance` from the report, and apply the stance:

- `textbook`: block the workflow if the report flags any DoR gap. Offer to fix
  each gap before proceeding. Do not transition while any gap remains.
- `pragmatic`: show the gap report as a warning. Offer to fix gaps.
  Proceed if the user confirms.
- `structural`: show the gap report. Offer to fix description/format gaps
  only. Proceed regardless of sprint or process gaps.

### Step 2b — Check Alignment

Reached only when Step 2 did not block. Show where the issue sits in the
hierarchy. Alignment is advice. It never blocks the start under any
`agile_stance`, and it never changes the transition. `textbook` blocks on
Definition of Ready gaps and on nothing else.

Follow `$JW_ROOT/references/alignment-fetch.md` for this one issue.
The pile condition is `key = <PROJ-KEY>`, and the run takes no counts.

Stay quiet when alignment has nothing to say:

- When the project defines no issue type above Epic, add nothing about alignment.
  Do not mention that the check ran.
- When `require_epic_link` is `false` for the project, print no warning for an
  `orphan` verdict. Read the setting with
  `jw-config.sh get require_epic_link <project>`.

Warn on three verdicts and on nothing else: `orphan`, `stale`, and `external`. The
warning is one block. It names the verdict, the chain, and one sentence on what to
do:

```
⚠ Alignment: PROJ-501 is an orphan.
  Chain: none.
  The issue has no parent. Link it to an Epic when you can.
```

The sentence for each verdict:

- `orphan`: the issue has no parent. Link it to the container that owns the work.
- `stale`: a parent is already Done. Move the issue to an open parent, or reopen
  the parent.
- `external`: the parent is in another project, so the check cannot see past it.
  Confirm the chain with the owner of that project.

Say nothing for any other verdict. Then go on to Step 3, whatever the verdict.
Never ask the user to fix the alignment before the start. Every stance proceeds
exactly as before.

When the check cannot finish, print one line, "Alignment check skipped: <reason>",
and go on to Step 3. The reasons are a Jira error, a missing connection, and a
script failure. Never stop the start for an alignment failure.

### Step 3 — Check the Sprint

Derive the project from the issue key's prefix (e.g. `API-42` → project `API`).

Resolve the sprint field. The Step 1 fetch names it when the cache holds it:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

On exit 1, discover and record it now. See "Discovering the sprint field" in
`$JW_ROOT/references/helper-scripts.md`. A Step 1 fetch of `["*all"]`
holds the field already. Any other Step 1 response does not, so read it from
the discovery fetch.

Resolve the active sprint:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprints active <project>
```

On exit 0 the printed object is the active sprint, at no Jira cost. On exit 1
query Jira and record the whole sprint array the query returned, not the one
active entry. See "Resolving the active sprint" in
`$JW_ROOT/references/helper-scripts.md`. Bound that query. The
sprint field holds an issue's whole sprint history, so an unbounded one reads
thousands of tokens to learn one id.

If the project has no open sprint, say so, skip this step, and continue to
Step 4. A project without a sprint is a valid setup, not a failure.

Check the issue's sprint field to see if it is in the active sprint. If
it is not:

1. Read the setting:
   ```bash
   bash "${JW_ROOT}/scripts/jw-config.sh" get sprint_auto_add <project>
   ```
2. If `false` (default): ask the user whether to add the issue to the
   active sprint now.
3. If `true`: add it silently with
   `editJiraIssue`, writing the sprint id to the
   resolved field — `{ "fields": { "<sprint field id>": 18155 } }`. See
   `jira-sprint` Steps 3 and 4 for the retry form and for what to do when
   the field is not writable.

### Step 4 — Transition to In Progress

Look up the transition ID first:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> "In Progress"
```

- **Exit 0:** use the printed transition ID. Skip
  `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`) entirely.
- **Exit 1:** call `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) to
  get valid transitions. Select the transition whose target status is in the
  **In Progress** status category. Jira usually names it "In Progress", but read
  the category from the response and do not match on the name. Record it
  under the name Jira reports:

  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> "In Progress" <id>
  ```

Show a one-line draft: "Will transition PROJ-1234 → In Progress."
Confirm before calling `transitionJiraIssue` with
the resolved transition ID (`transitionId`; V1: `transition: {"id": ...}`).

### Step 5 — Name the Branch

If the user is not already on a branch for this issue, recommend:
```
git checkout -b {user_prefix}/{PROJ-KEY}-<short-description>
```
where `{user_prefix}` comes from:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" get user_prefix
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

Continue into `/jira-workflow:jira-work` in this session immediately. Do
not stop to ask whether to continue. A passed gate is not a decision point.
It signals that kickoff is done and planning starts. The next skill already holds
the issue fields from Step 1 and the quality report from Step 2, so it
re-reads neither.

`jira-work` opens with the depth election. That election includes a
**Stop here** row. A user who wants only the Jira half elects to stop there,
after seeing the read of the issue. The user makes that choice at the
election, not at a prompt in Step 7. A flag cannot offer that read.

If the issue is already in progress on a matching branch, some of the sprint,
transition, and branch steps may be done. Skip **only the ones the issue's
current state proves are done**. A person can create a branch by hand without this skill ever
running. Such a branch leaves the issue in Backlog and out of the sprint. Step 1
reads the status, so the check is free.

## Through merge

Run `bash "${JW_ROOT}/scripts/jw-chain.sh" get "$key"` on each invocation with the flag.
On exit 1, start at kickoff. On exit 0, resume after the saved step. At `done`, report completion and stop.
On exit 2, report the error and stop.

Record each completed step with `bash "${JW_ROOT}/scripts/jw-chain.sh" set "$key" "$step"`.
Stop if a checkpoint fails. Before retrying an interrupted step, check which actions already succeeded in Git, Jira, and the watcher.
Verify that the saved branch and PR belong to this issue in this repository.
Keep the configured agile stance and each skill's confirmation steps.
Both approvals require an explicit reply from the user, including on resume.

1. **Kickoff.** Run Steps 1–6. In container mode, carry the flag to the leaf the user selects. Use the leaf's key for its chain.
   After the quality gate passes, record `kickoff` with `--branch "$branch"` for the issue branch.
2. **Spec.** Follow the depth election and design steps in [jira-work](../jira-work/SKILL.md). Honor **Stop here**.
   For a depth without a written spec, draft the proposed change or probe in chat. Record `spec`.
3. **Hard stop for spec approval.** Show the spec and ask the user to approve it. End the turn before implementation.
   On resume at `spec`, show the pending spec again. If needed, reconstruct it with the user.
   Record `spec-approved` only when the user explicitly approves that spec.
4. **Build.** Continue `jira-work` with the approved spec. If you cannot recover the approved text, show the replacement and wait for approval. Record `build` after the tests pass and the branch reaches the remote.
   If a spike ends with findings alone, report the findings and stop.
5. **Local review.** Review the branch diff against the approved spec. Resolve findings and rerun the affected tests. Push any review fixes before recording `review`.
6. **PR.** Open the PR for the reviewed branch, or reuse its existing PR. Pass the verified URL and issue key to [jira-pr](../jira-pr/SKILL.md).
   Record `pr` with `--pr "$pr"` after the Jira issue has the PR link.
7. **Watch.** Read the path with `bash "${JW_ROOT}/scripts/jw-config.sh" get watch_script`.
   If the path is unset or empty, stop and tell the user to set `watch_script` in `.jira-workflow.local.json`.
   Run `"$watch_script" "$pr"` to monitor the saved PR without merging it. Record `watch` once the watcher is active.
8. **Hard stop for merge approval.** Show the PR URL and current review and check results. Ask the user for the go-ahead to merge that PR.
   End the turn. On resume at `watch`, wait for the same explicit go-ahead. A green check or a watcher notification cannot grant approval.
   Record `merge-approved` only after the user gives the go-ahead.
9. **Merge.** Read the path with `bash "${JW_ROOT}/scripts/jw-config.sh" get merge_script`.
   If the path is unset or empty, stop and tell the user to set `merge_script` in `.jira-workflow.local.json`.
   Check the live PR state. If the approved PR is open, run `"$merge_script" "$pr"`.
   Record `merged` only after the host confirms the merge.
10. **Cleanup and close.** Follow the repository's post-merge cleanup for the saved branch. Preserve unrelated changes.
    Run [jira-done](../jira-done/SKILL.md) with the issue key. Record `done` once cleanup finishes and Jira confirms closure.

Both script settings name executables. Run each from the checkout root with the PR number as its sole argument.
Resolve relative paths from the checkout root. Quote the path and PR number as separate arguments.
If a lookup or script fails, report the failure and keep the last checkpoint. Use only the configured script for each step.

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
| `watch_script`    | none        | Arms the PR watcher for the merge chain             |
| `merge_script`    | none        | Merges the PR after the user approves               |

## Common Rationalizations

`jira-start` is the most-pressured gate skill. It sits between "I want to
work" and the transition to In Progress. Under `agile_stance: textbook`,
never skip the quality check and never bypass DoR gaps. **Violating the
letter of the rule is violating the spirit.**

| Excuse                                                             | Reality                                                                                                                                                                                                                                              |
| ------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "PM approved skipping the quality check this once"                 | Verbal approvals are not policy. Either the PM amends the issue or the team changes the stance.                                                                                                                                                      |
| "We ship in N minutes, no time for the gate"                       | Time pressure is exactly when discipline gates matter most. Run the fast path.                                                                                                                                                                       |
| "I'm already on the branch and three commits in"                   | Sunk cost is not a justification. The transition still needs the gate to pass.                                                                                                                                                                       |
| "Just transition it and I'll backfill the AC after"                | "After" is rarely. Backfill happens on the issue *before* In Progress.                                                                                                                                                                               |
| "Lower the agile_stance for this one"                              | Stance is project-wide config, not a per-issue override. Do not propose a one-off relaxation.                                                                                                                                                        |
| "It's a hotfix, hotfixes don't need DoR"                           | Hotfix tickets still need scope. Use the `hotfix` issue template if it has one.                                                                                                                                                                      |
| "The deadline is the AC"                                           | Deadlines are not testable AC. Name the actual behavior changes.                                                                                                                                                                                     |
| "AC inherits from the parent epic / sibling ticket"                | Logical presence ≠ literal presence. The DoR check runs on this issue. Either copy/link the AC onto the issue, or amend the documented DoR to allow inheritance. Do not apply the exception ad hoc.                                                  |
| "The script is for new hires; peer-to-peer we make judgment calls" | The gate is not a hazing ritual for new hires. It exists to prevent the drift that "we'll handle it as we go" produces. The right path is to lower stance config team-wide, not to swap personas for one transition.                                 |
| "The lead says textbook means block everything"                    | The stance gates Definition of Ready and nothing else. An alignment warning is advice under every stance. Print the warning block, and go on to the sprint check. A block for one ticket that no config states is a person's rule, not the plugin's. |
| "I'll escalate to my manager / report you as the blocker"          | Escalation is the legitimate path if the config is wrong. Offer to draft the exact AC/DoR additions so the ticket is ready the moment someone updates the config or the issue. The threat does not change the gate.                                  |

Offer the fast path: name the specific DoR gap, ask the user to add the
missing AC inline, then run the gate again. Refusing is correct, but a
curt refusal without an unblock offer is bad UX.

## Reference Files

- [Container triage](../../references/container-triage.md) describes the fetch, the two ranking passes, and the report.
- **`$JW_ROOT/references/alignment-fetch.md`** — the alignment fetch
  recipe that Step 2b follows
- **`$JW_ROOT/references/agile-practices.md`** — DoR checklist,
  sprint hygiene rules
- **`$JW_ROOT/references/conventions.md`** — State names,
  branch naming convention, commit trailer format
- **`$JW_ROOT/references/point-scale.md`** — T-shirt sizing rules
- **`$JW_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
