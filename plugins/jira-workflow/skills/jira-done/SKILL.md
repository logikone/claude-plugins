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

Call `mcp__claude_ai_Atlassian__getJiraIssue`. Confirm the current status
is In Review (the expected status). If it is still In Progress, flag this
and ask the user whether to proceed.

### Step 2 — DoD Check (stance-dependent)

Read `agile_stance` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present).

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

### Step 3 — Transition to Done

The issue key's prefix is its project (e.g. `API-42` → project `API`). Look up the
transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>]["Done"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` and
  select "Done". Write the newly-discovered project/issueType/fromStatus/toStatus →
  transition ID mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.

Present draft: "Will transition PROJ-1234 → Done."
Confirm, then call `mcp__claude_ai_Atlassian__transitionJiraIssue` with the
resolved transition ID.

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
| "I edited the AC — the failed bullets are gone, close against new AC"  | An AC edited mid-flight to drop the failed criteria *relabels* the gap, it doesn't close it. Distinguish honest scope-cut amendment (with explicit owner sign-off and rationale on the issue) from erasure under duress. Don't sign the close on the second. |

If the AC is genuinely out of date and the work meets the *intended* scope,
amend the AC with the team in a comment. Do not fold the gate instead.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/agile-practices.md`** — DoD checklist
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  project/issue type/status; source of truth for transition lookups before
  falling back to a live Jira call
