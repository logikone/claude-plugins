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
allowed-tools: ["Bash", "Read", "Write", "Skill", "ToolSearch", "mcp__jira-workflow__issue_types", "mcp__jira-workflow__issue_brief"]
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

### Step 0 — Load the Tools and the Cloud ID

In Claude Code, load the tools before the first Jira call. Send this `ToolSearch` call and the
cloud ID read in one message. See "Before the first Jira call" in
`$JW_ROOT/references/atlassian-connector.md` for the V1 names and a cache miss.

```text
ToolSearch({query: "select:mcp__jira-workflow__issue_brief,mcp__jira-workflow__issue_types,mcp__claude_ai_Atlassian_MCP__getJiraIssue,mcp__claude_ai_Atlassian_MCP__editJiraIssue,mcp__claude_ai_Atlassian_MCP__transitionJiraIssue,mcp__claude_ai_Atlassian_MCP__searchJiraIssuesUsingJql,mcp__claude_ai_Atlassian_MCP__executeRead,mcp__claude_ai_Atlassian_MCP__getAccessibleAtlassianResources"})
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Pass the printed ID as `cloudId` on every Jira call.

### Step 1 — Load the Issue

Derive the project from the issue key. Run `bash "${JW_ROOT}/scripts/jw-dor.sh" fields <project>`.
Use the issue key as `key`. For a missing tool, use the printed fields.
Call `issue_brief`. If it returns an error, report the error to the user and stop; do not retry through a raw `getJiraIssue`. If `issue_brief` is still missing after the ToolSearch load, call `getJiraIssue` with `fields` set.
On V2, pass `fieldsByKeys: true` with the fallback call.
Pass the `Raw:` path to a script. Never read the file into the conversation.

If the script prints `["*all"]`, reuse the all-fields fallback reply or call `getJiraIssue` once with `fields: ["*all"]`.

For discovery or fallback, run `printf '%s' "${TMPDIR:-/tmp}"` first.
Use the output as the absolute directory in `<directory>/jw-brief/<KEY>-discovery.json`. Replace `<KEY>` with the issue key.
Create the parent directory with `mkdir -p -m 700 "${TMPDIR:-/tmp}/jw-brief"`.
If the host saved the reply to a file, copy that file with `cp` to the absolute target path.
Otherwise, pass the complete inline reply to the Write tool at that path. The Write tool does not expand variables.
Save the V2 reply as it is. Save the V1 reply as it is. Never copy a page by hand.
Stop if the host cannot save the complete reply.
If points or sprint reads `not fetched`, finish the Step 2 check first.
Offer `/jira-workflow:jira-setup` only if the role remains unknown after discovery.

The `Hierarchy level:` line gives `issuetype.hierarchyLevel`. If the level is above 0, use **Container mode**.
If the level is missing (`not set`) and the type name is `Epic`, use **Container mode**.
For all other issues, continue to Step 2.

### Container mode

Use the container's saved reply for the Step 2 quality check.
Keep the description and acceptance criteria checks.
The DoR script omits story points and the epic link for this tier.
Apply the stance to the container transition. Show gaps and suggest fixes in chat.
The ranking stays available under every stance.

Skip Step 2b (alignment), Step 3 (sprint), Step 5 (branch), and Step 7 (handoff to `jira-work`).
Follow [the container triage recipe](../../references/container-triage.md). For candidate DoR checks, follow Steps 1 and 2, including the exit 3 retry.
It saves the Jira pages and runs `jw-rank.sh`. Show its Epic rankings and leaf groups in place of Step 6.

After the report, offer once to move the container to In Progress if Step 2 permits the transition
and the container still needs it. Show the draft from Step 4. Use Step 4 to apply it only after confirmation.
This transition is the only Jira write in container mode.

If the first child count is zero, print “No child issues” and offer only the eligible transition.
If Start now has entries, ask the user to pick a leaf or stop. Otherwise, end here.
A pick starts `jira-start` again at Step 1 with the leaf key and the normal leaf workflow.

### Step 2 — Check Quality

Set `raw_path` to the brief's `Raw:` path. For discovery or fallback, set it to the absolute target path from Step 1.
Before each check, run `jq -e 'has("issues")' "$raw_path"` on the saved reply.
Add `--omitted-is-unset` when the saved reply has the top-level `issues` key. The V1 reply has no such key.
Add `--fetched all` if the request used `fields: ["*all"]`.
Pass the applicable flags to `bash "${JW_ROOT}/scripts/jw-dor.sh" check` before `"$raw_path"`.

If the check exits 3, a field role is missing for this issue type.

1. Call `getJiraIssue` with `fields: ["*all"]`.
2. Follow Step 1 to copy the host file with `cp` or save the inline reply with the Write tool.
   Set `raw_path` to the absolute target path.
3. Test the saved reply for the top-level `issues` key again. Rerun the check with the matching flags and `--fetched all`.
   Stop if the report is still incomplete.

Evaluate gaps only from the complete report.

The script reads the stance, points scale, and epic-link setting. It skips story points and the epic link above level 0.
It also skips points for `points_scale: none` and the epic link for `require_epic_link: false`.
Follow steps 4 and 5 of "Running the DoR Check" in `$JW_ROOT/references/conventions.md`:

- Review a gap that carries `second_opinion: true`. Accept it only under the
  rule there, and show the quoted lines.
- Record each entry in `discovered` in the cache.

Before editing the description to fix a gap, call `issue_brief` with `description: "full"`.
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

Resolve the sprint field. The brief names it when the cache holds it.

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
```

On exit 1, use the saved reply if it contains a sprint field.
Record the field as described in "Discovering the sprint field" in `$JW_ROOT/references/helper-scripts.md`.
If the field remains unknown, offer `/jira-workflow:jira-setup` and skip sprint placement.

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

Use the brief's active `Sprint:` line or the active entry in the saved reply.
If the issue is outside the active sprint:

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
the resolved transition ID as a string in `transitionId`. Only V1 takes `transition: {"id": ...}`.
Take the new status from the reply. Do not read the issue again.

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
Pass the Step 2 quality report to `jira-work`.
When Step 1 produced a brief, name the brief and its `Raw:` path in the handoff.
`jira-work` uses both when the handoff names them. Otherwise, it calls `issue_brief`.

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
