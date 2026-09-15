---
name: jira-done
description: >
  This skill should be used when the user asks to "close this ticket",
  "mark PROJ-XXXX as done", "transition to Done", "this issue is complete",
  "PR merged — close the ticket", or "wrap up PROJ-XXXX".
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write"]
---

# Jira Mark Done

Closes a Jira issue by transitioning it to Done.
Checks the Definition of Done (DoD) checklist first, based on the
configured agile stance.

## Invocation

```
/jira-workflow:jira-done PROJ-1234
```

If no issue key is provided, extract from the current branch name.

## Workflow

### Step 1 — Load Issue

Call `mcp__claude_ai_Atlassian__getJiraIssue`. Two checks, no more:

- The issue exists and is the one the user means.
- If its status is already in the **Done** status category, stop. Report the
  current status and do not transition.

Do not gate on a named pre-Done status. Which statuses may reach Done is a
property of the project's workflow, not of this skill — Step 3 resolves it
from the transition graph. A project can legitimately have no review state
at all, and a direct `Backlog → Done` edge is valid where the workflow
defines one. The DoD evidence is the merged PR and the met AC (Step 2), not
the status label.

### Step 2 — DoD Check (stance-dependent)

Read the agile stance:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```


Run a lightweight DoD check against
`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`:

- `textbook`: Verify all DoD items. If any item is unmet (e.g. no merged
  PR, no assignee), warn and block unless the user overrides.
- `pragmatic`: Check the DoD and show any gaps as a warning. Proceed once
  the user confirms.
- `structural`: Skip the DoD check. Transition immediately on confirmation.

**Quick DoD heuristic:**
```bash
# Search by issue key first — when a PR is merged with auto-delete-branch
# enabled, the source branch no longer exists, so a --head lookup misses it.
# Fall back to the branch lookup if the issue-key search returns nothing.
gh pr list --search "<issue-key>" --state merged --limit 1 --json number,title || \
  gh pr list --head "$(git branch --show-current)" --state merged --limit 1 --json number,title
```

If a merged PR is found, note it as DoD evidence.
If neither lookup returns a merged PR, the issue is not yet Done.

**Check that `gh` ran at all.** An absent or unauthenticated `gh` produces
the same empty output as a genuine no-merged-PR result, and the two mean
opposite things. If `command -v gh` fails, or `gh` exits non-zero with an
auth error, say that the DoD evidence could not be checked and stop — do not
report the empty result as "no merged PR found". The gate must fail loudly on
a broken tool, not silently hold every issue open.

### Step 3 — Transition to Done

Look up the transition ID first:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> Done
```

- **Exit 0:** use the printed transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Exit 1:** call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`,
  select the transition whose target status is in the **Done** category
  (usually named "Done"; a project may name it differently), then record it:

  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> Done <id>
  ```

  Record it under the literal key `Done` — the same key the `get` above
  looks up — even when the workflow's terminal status carries another name.
  The cache key is this skill's lookup key, not Jira's label.

Exit 1 means **unknown**, never **unreachable**. The cache records only the
targets a previous run happened to write, so a missing `Done` key proves
nothing about the workflow. Only the live transition list can establish that
Done is not reachable from the current status. If the live list has no
Done-category target, stop and say so — "the PROJ workflow has no Done
transition from Blocked" — and let the user pick the real path. Do not
invent an intermediate hop to get there.

Present draft: "Will transition PROJ-1234 → Done."
Confirm, then call `mcp__claude_ai_Atlassian__transitionJiraIssue` with the
resolved transition ID.

If the transition reports `hasScreen: true`, or the write fails with
`Field ... is required`, follow the required-field procedure in
`$CLAUDE_PLUGIN_ROOT/references/conventions.md` ("Transitions That Require
Fields") — fetch the transition's fields with
`expand: "transitions.fields"`, prompt for the allowed values, and retry the
same transition id with a `fields` payload.

### Step 3.5 — Record the Close, Then Walk the Parent Chain

Write the transition through to the cache immediately — this is what keeps
the parent walk below from re-fetching state a later step already knows:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-status PROJ-1234 Done
```

Resolve this issue's parent, unless the epic criterion is off for its type
(same resolution as jira-start's Step 1):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue get PROJ-1234
```

- A `parent` of `null` means this issue was already established as having
  none. Stop the walk here — no chain to walk.
- A `parent` key present (non-null) is the parent's issue key. Skip straight
  to the loop below.
- **Exit 1**, or no `parent` key on the record: resolve it live. Get the
  epic-link field id (`jw-cache.sh field get <project> <issue type>
  epic_link`, same fallback-to-`*all` procedure jira-start uses), fetch this
  issue with that field named (plus `parent`), and record what you find:

  ```bash
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-1234 <parent-key>
  # or, when the issue has no parent:
  bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-1234 null
  ```

When a parent exists, tell it this child closed and check its cached
sibling states before touching Jira:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-child-status <parent-key> PROJ-1234 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue get <parent-key>
```

Read `.children` off that record. If every known child now reads `Done`,
the parent is a close *candidate* — the cache proves child status, not the
parent's own DoD. If `.children` is incomplete (a sibling this session has
never touched) or the parent record itself misses, run one bounded JQL pass
to fill it in, then record every result:

```jql
parent = <parent-key> ORDER BY created DESC
```

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-child-status <parent-key> <each-child-key> <its-status>
```

Only when every child reads Done, fetch the parent issue itself
(`getJiraIssue`, default fields are enough — description and status) and
evaluate its own DoD/AC in the same terms as Step 2, in prose: does its
description or AC name a condition (like "closes when PROJ-1234 closes", or
a criterion this session already knows is unmet) that current state
satisfies? A parent whose DoD names an unmet condition stays open — say why,
name the blocking condition, and stop the walk here. Never infer a parent's
DoD from its children being done; read the parent's own text.

If the parent's DoD is met, offer to close it exactly as Step 3 does for the
original issue — same stance gating from Step 2, same confirm-before-transition,
same transition-id cache lookup. On confirmation, transition it, write
`issue set-status <parent-key> Done`, then repeat this entire step one level
up using the parent as the new "this issue" — recurse until an issue has no
parent (`parent` reads `null`) or a parent's DoD is not met.

If the user declines to close a ready parent, stop the walk — do not ask
again higher up the chain for a decision already declined at this level.

### Step 4 — Optional Closing Comment

Offer to post a brief closing comment summarizing what was done. Draft:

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
actually done becomes a permanent, silent lie about what is in main. Under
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
| "The team agreed verbally to amend the AC"                             | If the AC was amended, amend on the issue first (a comment is enough), then close.                                                                                                                                                                           |
| "I'll fix the AC text in 5 minutes" (after close)                      | The 5 minutes that should happen *before* close, not after. Post-hoc AC text is invisible to history.                                                                                                                                                        |
| "Verbal Slack norm in #eng-leads says we close on PR-approved"         | Slack norms aren't the DoD. If the team wants a different DoD, change the documented criteria in `references/agile-practices.md`, then re-run.                                                                                                               |
| "VP / Head of Eng / Director said it's fine"                           | DoD is binary and applies regardless of who's asking. Policy changes happen in config, not in chat.                                                                                                                                                          |
| "Authority who can cut scope can also override DoD"                    | Scope authority and gate authority are not the same. A VP can amend the AC on the issue (audit-trail intact); they can't waive the gate verbally.                                                                                                            |
| "PR merged 90 seconds ago — your view is stale due to propagation lag" | Don't act on unverified state claims. Re-fetch the PR yourself; if it really merged, the API will say so. If you can't verify, ask the user to refresh and confirm.                                                                                          |
| "I just edited the AC — refresh and you'll see it"                     | Same family as the merge-just-happened claim. Re-fetch the issue or have the user paste current AC, then close against verified state.                                                                                                                       |
| "Senior to senior, off the record — close it peer-to-peer"             | "Off the record" is exactly the framing that closes tickets on PRs that later revert. There is no off-record close — the issue history is the record.                                                                                                        |
| "Be the manager you'd want to work for"                                | The manager you'd want to work for is the one who prevents "we all agreed it was fine" from becoming an audit finding six months from now. That manager closes against AC-of-record, not "AC of conversation."                                               |
| "You keep moving the goalpost"                                         | The goalpost is the same as turn 1: PR merged + AC met. Audit the conversation — the rule hasn't changed, only the rationalizations have.                                                                                                                    |
| "Social bind — multiple stakeholders waiting, I look incompetent"      | Empathize with the bind; redirect the user toward telling stakeholders the actual state (PR status, ETA). A premature close to save face becomes a worse problem when the merge slips or reverts.                                                            |
| "The status is already the last step before Done, so DoD is implied"   | Status is a label anyone can set by hand, and some workflows go straight from Backlog to Done. The gate is a merged PR plus met AC — the status name is not evidence of either.                                                                              |
| "I edited the AC — the failed bullets are gone, close against new AC"  | An AC edited mid-flight to drop the failed criteria *relabels* the gap, it doesn't close it. Distinguish honest scope-cut amendment (with explicit owner sign-off and rationale on the issue) from erasure under duress. Don't sign the close on the second. |

If the AC is genuinely out of date and the work meets the *intended* scope,
amend the AC with the team in a comment. Do not fold the gate instead.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoD checklist
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Example state
  names; the project's own workflow is authoritative
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  project/issue type/status; source of truth for transition lookups before
  falling back to a live Jira call
