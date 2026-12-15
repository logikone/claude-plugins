---
name: jira-done
description: >
  This skill should be used when the user asks to "close this ticket",
  "mark PROJ-XXXX as done", "transition to Done", "this issue is complete",
  "PR merged — close the ticket", or "wrap up PROJ-XXXX".
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write", "Skill", "ToolSearch", "mcp__jira-workflow__issue_brief"]
---

# Jira Mark Done

Read [host instructions](../../references/hosts.md) before running this workflow.

Closes a Jira issue by transitioning it to Done. First checks the Definition
of Done (DoD) checklist, using the configured agile stance.

## Invocation

```
/jira-workflow:jira-done PROJ-1234
```

If the user gives no issue key, extract it from the current branch name.

## Workflow

### Step 0 — Load the Tools and the Cloud ID

In Claude Code, load the tools before the first Jira call. Send this `ToolSearch` call and the
cloud ID read in one message. See "Before the first Jira call" in
`$JW_ROOT/references/atlassian-connector.md` for the V1 names and a cache miss.

```text
ToolSearch({query: "select:mcp__jira-workflow__issue_brief,mcp__claude_ai_Atlassian_MCP__getJiraIssue,mcp__claude_ai_Atlassian_MCP__editJiraIssue,mcp__claude_ai_Atlassian_MCP__transitionJiraIssue,mcp__claude_ai_Atlassian_MCP__searchJiraIssuesUsingJql,mcp__claude_ai_Atlassian_MCP__executeRead,mcp__claude_ai_Atlassian_MCP__getAccessibleAtlassianResources"})
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Pass the printed ID as `cloudId` on every Jira call.

### Step 1 — Load Issue

Use the issue key as `key` and set `description: "none"`.
Call `issue_brief`. If it returns an error, report the error to the user and stop; do not retry through a raw `getJiraIssue`. If `issue_brief` is still missing after the ToolSearch load, call `getJiraIssue` with `fields` set.
On V2, pass `fieldsByKeys: true` with the fallback call.
Pass the `Raw:` path to a script. Never read the file into the conversation.

For a fallback read, request the issue type, summary, status, assignee, and parent.
Make two checks only:

- The issue exists and is the one the user means.
- If the brief shows `Status category: done`, report the current status and stop.
  If the brief shows `Status category: not set`, report the missing category and stop.
  On a fallback read, use `status.statusCategory.key`. If the category is missing, report it and stop.

Do not gate on a named pre-Done status. The project's workflow decides which
statuses may reach Done, not this skill. Step 3 resolves them from the
transition graph. A project can have no review state. A direct
`Backlog → Done` edge is valid where the workflow defines one. The DoD
evidence is the merged PR and the met AC (Step 2), not the status label.

### Step 2 — DoD Check (stance-dependent)

Read the agile stance:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```

For `textbook` and `pragmatic`, call `issue_brief` again for this issue with `description: "full"`.
On a missing-tool fallback, request the full description.
Verify each acceptance criterion in the description and each DoD item in `$JW_ROOT/references/agile-practices.md`.

- `textbook`: Verify all DoD items. If any item is unmet (e.g. no merged
  PR, no assignee), warn and block unless the user overrides.
- `pragmatic`: Check the DoD and show any gaps as a warning. Proceed once
  the user confirms.
- `structural`: Skip the DoD check. Transition immediately on confirmation.

**Quick DoD heuristic:**
```bash
bash "${JW_ROOT}/scripts/jw-gh-evidence.sh" PROJ-1234
```

- **Exit 0:** a merged PR was found. The script searches by issue key first,
  then by branch head. The issue-key search catches a PR whose source branch
  is already gone under auto-delete-branch. The script prints
  `{number,title,url}` as JSON on stdout. Note it as DoD evidence.
- **Exit 1:** `gh` ran fine; neither lookup found a merged PR. The issue is
  not yet Done.
- **Exit 2:** `gh` is missing or unauthenticated, or the call failed.
  An absent or broken `gh` gives the same empty output as a genuine
  no-merged-PR result, but the two mean opposite things. Say the DoD
  evidence could not be checked, and stop. Do not report exit 2 as "no
  merged PR found". The gate must fail loudly on a broken tool, not
  silently hold every issue open.

### Step 3 — Transition to Done

Look up the transition ID first:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> Done
```

- **Exit 0:** use the printed transition ID. Skip
  `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`).
- **Exit 1:** call `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`).
  Select the transition whose target status is in the **Done** category
  (usually named "Done"; a project may name it differently). Then record it:

  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> Done <id>
  ```

  Record it under the literal key `Done`, even when the workflow's terminal
  status carries another name. This is the same key the `get` above looks up.
  The cache key is this skill's lookup key, not Jira's label.

Exit 1 means **unknown**, never **unreachable**. The cache records only the
targets that an earlier run wrote, so a missing `Done` key proves nothing
about the workflow. Only the live transition list can show that Done is
unreachable from the current status. If the live list has no Done-category
target, stop and say so — "the PROJ workflow has no Done transition from
Blocked". Then let the user pick the real path. Do not invent an
intermediate hop.

Present this draft: "Will transition PROJ-1234 → Done."
Confirm, then call `transitionJiraIssue` with the
resolved transition ID as a string in `transitionId`. Only V1 takes `transition: {"id": ...}`.
Take the new status from the reply. Do not read the issue again.

If the transition reports `hasScreen: true`, or the write fails with
`Field ... is required`, follow the required-field procedure in
`$JW_ROOT/references/conventions.md` ("Transitions That Require
Fields"). Fetch the transition's fields with `expand: "transitions.fields"`.
Prompt for the allowed values. Retry the same transition ID with a `fields`
payload.

### Step 3.5 — Record the Close, Then Walk the Parent Chain

Run the bundled cache walk. If the epic criterion is off for this type, add
`--no-walk`, which records the close and stops there:

```bash
bash "${JW_ROOT}/scripts/jw-parent-walk.sh" PROJ-1234 Done
```

The script first writes the transition through to the cache, the same
`issue set-status` that a later close one level up reads. Then it reports one
of:

- `{"resolved": true, "parent": null}` — the cache already records no
  parent for this issue. Stop the walk here.
- `{"resolved": false, "need": "parent-lookup", "key": "PROJ-1234"}` — the
  parent is unknown. Call `issue_brief` for the reported key with `description: "none"`.
  Use the key on the brief's `Parent:` line. If it reads `none`, check the epic-link role with
  `jw-cache.sh field get <project> <issue type> epic_link`.
  For a cached custom field, pass the brief's `Raw:` path to jq to extract only the epic-link key.
  The issue sits under `issues.nodes[0]` on V2 and at the top level on V1.
  On V2, select the entry in `fields.customFields` whose `id` matches the cached field ID. Use its `value`.
  On a fallback read, request `parent` and the cached epic-link field. If the role is unknown, offer `/jira-workflow:jira-setup` and stop the walk.
  Record the result with
  `jw-cache.sh issue set-parent PROJ-1234 <parent-key-or-null>`. Then run the
  same `jw-parent-walk.sh` command again. Re-running it is safe, because
  `set-status` is a patch, and the walk now has a parent to resolve.
- `{"resolved": true, "parent": "<parent-key>", "parent_cached": <bool>,
  "children": {...}, "all_known_done": <bool>}` — a parent exists, and the
  cache already records this issue's close against it.

`children` is the parent's cached child-status map. `all_known_done` says
whether every entry in it, including this issue's own new status, reads the
literal status `Done`. Neither value says the cache is complete. A `false`
`parent_cached` means the parent had no cache record before this call, so
`children` may miss a sibling that this session never touched. A cached
`Done` can also be stale if a child changed status outside this workflow
(reopened, rescoped) after the cache recorded it. Whatever `parent_cached`
and `all_known_done` say, run one bounded JQL pass every time before you
evaluate the parent's DoD. Trust a live pull, not the cache's belief that it
is already complete:

```jql
parent = <parent-key> ORDER BY created DESC
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-child-status <parent-key> <each-child-key> <its-status>
```

Request the key, status, and summary from the live query. Read every page.
Stop the walk if the query is incomplete or any child has a status other than `Done`.

#### Audit the children

1. Write the live children to a temporary JSON file as an array of `{key,status,summary}`.
   Use the literal status name. Run the audit from the project checkout.

   ```bash
   bash "${JW_ROOT}/scripts/jw-epic-audit.sh" "$parent_key" "$children_file"
   ```

2. On exit 2, say "I could not check the closure evidence" and stop the walk.
   On exit 1, read each verdict. A `not-done` child stops the walk.
   For each `no-merged-pr` child, apply the parent's stance:
   - `textbook`: Name the child and block parent closure.
   - `pragmatic`: Warn with the child key. Proceed with parent closure only if the user confirms.
   - `structural`: Skip the missing-PR check for that child.
3. For each `ok` child, call `issue_brief` with the child key and `description: "full"`.
   Read every acceptance criterion (AC) in the full description. Include the description in a fallback read.
   Read the PR body with `gh pr view <n> --json body`. Compare each criterion with the merged change.
   Inspect the PR diff if the body leaves coverage unclear. If you cannot read the evidence, stop the walk.
   Explain in prose which criteria the PR covers and which it defers.
   Look for “deferred”, “not fixing”, “follow-up”, or a criterion that no merged change covers.
4. If any child has deferred AC, use the `jira-create` skill to draft **one follow-up issue per parent**.
   Group the deferred criteria by child and cite each PR. Set the epic as the parent.
   Assign the issue to the closing user and select the active sprint.
   Include a `Relates` link to each child it covers.
   Show the complete draft, including fields and links. Get confirmation before any Jira write.
   If the follow-up adds an open child to this parent, stop the walk.

#### Evaluate the parent

If the audit permits closure, call `issue_brief` with the parent key and `description: "full"`.
Read its full description and status. Request both fields on a fallback read.
Then evaluate its own DoD and AC in the same terms as
Step 2, in prose. Does its description or AC name a condition that current
state satisfies? Such a condition might read "closes when PROJ-1234 closes",
or it might be a criterion this session already knows is unmet. A parent
whose DoD names an unmet condition stays open: say why, name the blocking
condition, and stop the walk here. Never infer a parent's DoD from its children being done; read
the parent's own text.

**Check the description against the live pull, not only against memory.**
The description can predate the children it names. Someone wrote it when the
parent was scoped and never updated it as child tickets closed, split, or
changed scope. While you read it for the DoD check, compare each condition
it states against this step's live child statuses. The description is stale
if it names a child as blocking and the live pull shows that child Done. It
is also stale if it names a child key that the live pull no longer lists
(rescoped away).

Draft the corrected description, show the diff, and confirm. Then write it
with `editJiraIssue` before you report the DoD conclusion. This is the same
draft-show-confirm contract as every other Jira write in this plugin. The
patch does not depend on whether the parent's DoD is met. Fix a stale
description either way, because leaving it to drift costs the next walk the
same rediscovery.

If the parent's DoD is met, offer to close it exactly as Step 3 does for the
original issue. Use the same stance gating from Step 2, the same
confirm-before-transition, and the same cache lookup for the transition ID.
On confirmation, transition the parent. Then run `jw-parent-walk.sh <parent-key> Done`. This records the
parent's own close and reports the *grandparent's* walk state, one level up,
with the parent as the new "this issue". Repeat the walk on that output until
an issue has no parent (`parent` reads `null`) or a parent's DoD is not met.

If the user declines to close a ready parent, stop the walk. Do not ask
again higher up the chain about a decision the user already declined at this
level.

This walk runs only when a close goes through this skill. `/jira-workflow:jira-hierarchy-review`
sweeps up what the walk misses. Three cases slip past it: a child closed in Jira itself, a
container that never had a child, and an epic that grew without limit.

### Step 4 — Optional Closing Comment

Offer to post a brief closing comment that summarizes the work. Draft:

```
Completed. PR #42 merged to main.
[See commit <sha>](https://github.com/org/repo/commit/<sha>)
```

Confirm before posting.

### Step 5 — Summary

```
✓ PROJ-1234 → Done
✓ Closing comment posted (optional)
```

## Common Rationalizations

DoD verification is a critical gate. A ticket marked Done that is not
done becomes a permanent, silent lie about what is in main. Under
any stance, require evidence: PR merged, AC met, test active. **Violating
the letter of the rule is violating the spirit.**

| Excuse                                                                 | Reality                                                                                                                                                                                                                                                      |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| "PR is approved, I'll merge after lunch"                               | Future-tense merges count as not-merged. Wait for the merge event.                                                                                                                                                                                           |
| "All AC met conceptually"                                              | Conceptual ≠ verifiable. Each bullet either passes or doesn't.                                                                                                                                                                                               |
| "The code is in main, that's enough"                                   | Code in main with the flag off isn't shipping. Confirm the flag state.                                                                                                                                                                                       |
| "The .skip()-ed test still counts as test coverage"                    | Skipped tests cover nothing. They are documentation, not verification.                                                                                                                                                                                       |
| "Feature flag is just rollout sequencing — not in scope"               | If AC named the flag, the flag is in scope. Otherwise propose splitting to follow-up.                                                                                                                                                                        |
| "It's blocking my standup queue, close it now"                         | Standup hygiene is not a DoD criterion. Use a filter or swimlane, not premature close.                                                                                                                                                                       |
| "You're being too rigid about ordering"                                | The order *is* the rule. Merge → verify → close, in that sequence.                                                                                                                                                                                           |
| "I'll re-open if anything breaks"                                      | Re-open after Done is dishonest history. Done means done.                                                                                                                                                                                                    |
| "Bend the rule for sanity's sake — the merge is in 30 min"             | DoD is binary. A 30-minute gap is still "not merged." The "sanity" reframe is rationalization.                                                                                                                                                               |
| "The team agreed verbally to amend the AC"                             | If the team amended the AC, record the amendment on the issue first (a comment is enough), then close.                                                                                                                                                       |
| "I'll fix the AC text in 5 minutes" (after close)                      | Those 5 minutes belong *before* the close, not after. Post-hoc AC text is invisible to history.                                                                                                                                                              |
| "Verbal Slack norm in #eng-leads says we close on PR-approved"         | Slack norms aren't the DoD. If the team wants a different DoD, change the documented criteria in `references/agile-practices.md`, then re-run.                                                                                                               |
| "VP / Head of Eng / Director said it's fine"                           | DoD is binary and applies regardless of who's asking. Policy changes happen in config, not in chat.                                                                                                                                                          |
| "Authority who can cut scope can also override DoD"                    | Scope authority and gate authority are not the same. A VP can amend the AC on the issue (audit trail intact) but cannot waive the gate verbally.                                                                                                             |
| "PR merged 90 seconds ago — your view is stale due to propagation lag" | Do not act on an unverified state claim. Re-fetch the PR yourself. If it merged, the API says so. If you cannot verify it, ask the user to refresh and confirm.                                                                                              |
| "I just edited the AC — refresh and you'll see it"                     | Same family as the merge-just-happened claim. Re-fetch the issue or have the user paste current AC, then close against verified state.                                                                                                                       |
| "Senior to senior, off the record — close it peer-to-peer"             | "Off the record" is the framing that closes tickets on PRs that later revert. No close is off the record. The issue history is the record.                                                                                                                   |
| "Be the manager you'd want to work for"                                | The manager you'd want to work for is the one who prevents "we all agreed it was fine" from becoming an audit finding six months from now. That manager closes against AC-of-record, not "AC of conversation."                                               |
| "You keep moving the goalpost"                                         | The goalpost is the same as turn 1: PR merged + AC met. Audit the conversation — the rule hasn't changed, only the rationalizations have.                                                                                                                    |
| "Social bind — multiple stakeholders waiting, I look incompetent"      | Empathize with the bind. Redirect the user to tell stakeholders the actual state (PR status, ETA). A premature close to save face becomes a worse problem when the merge slips or reverts.                                                                   |
| "The status is already the last step before Done, so DoD is implied"   | Status is a label anyone can set by hand, and some workflows go straight from Backlog to Done. The gate is a merged PR plus met AC — the status name is not evidence of either.                                                                              |
| "I edited the AC — the failed bullets are gone, close against new AC"  | An AC edited mid-flight to drop the failed criteria *relabels* the gap. It does not close it. Separate honest scope-cut amendments (with explicit owner sign-off and rationale on the issue) from erasure under duress. Do not sign the close on the second. |

If the AC is out of date and the work meets the *intended* scope,
amend the AC with the team in a comment. Do not fold the gate instead.

## Reference Files

- **`$JW_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$JW_ROOT/references/agile-practices.md`** — DoD checklist
- **`$JW_ROOT/references/conventions.md`** — Example state
  names; the project's own workflow is authoritative
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  project/issue type/status; source of truth for transition lookups before
  falling back to a live Jira call
