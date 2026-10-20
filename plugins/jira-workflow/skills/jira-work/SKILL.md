---
name: jira-work
description: This skill should be used when the user asks to "continue work on PROJ-XXXX", "pick this issue back up", "plan out PROJ-XXXX", "what's next on this ticket", or wants to resume implementation of an issue that is already in progress. Also invoked by jira-start once its quality gate passes.
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write", "Edit", "Skill", "Agent"]
---

# jira-work

Continue an issue from Jira kickoff into planning and implementation. `jira-start`
owns the Definition-of-Ready gate and hands off here only once that gate passes.
This skill never re-runs the gate and never bypasses it.

The user elects planning depth. This skill owns that classification and does not
hand it to another skill to redo.

## Boundary

- No pull request. No status transition, forward or backward.
- Work ends at a pushed branch. This skill then recommends the next command.
- Every Jira write is drafted, shown, and confirmed before it is sent.

## Step 7a — Depth election

Read the issue: type, description, acceptance criteria, points, and linked
issues. When `jira-start` handed off, its fetch already holds them. Run
standalone, fetch the issue the way `jira-start` Step 1 does, because points
and the sprint live in custom fields that a bare `getJiraIssue` leaves out. See
"Fetching Custom Fields" in `$CLAUDE_PLUGIN_ROOT/references/conventions.md`.
Then print a short read and ask. `AskUserQuestion` is a deferred tool.
Load its schema with `ToolSearch` before calling it.

Print the read before the question. Include the repo, because nothing upstream
proves the working directory is the right one for this issue:

```
PROJ-1234 — Bug — 3 points — sprint 14
repo: claude-plugins @ main, 0 commits on this branch
Has reproduction steps. Handler flow exists here.
Still has 2 unresolved DoR gaps.
Recommend: Bounded.
```

Then ask, offering all five rows every time:

| Election | Meaning | Artifact |
| -------- | ------- | -------- |
| **Spike** | Feasibility question. Output is an answer; code is throwaway. | Findings comment |
| **Bounded** | The flow exists here. Short design in chat, then a red/green loop. | None |
| **Architectural** | New subsystem or changed interface others depend on. | Spec file + plan comment |
| **Just do it** | Typo, mechanical chore, single-line change. | None |
| **Stop here** | Jira kickoff only. No planning, no code. | None |

**The election is always asked.** Show the recommendation; never apply it.
Choosing **Stop here** ends the session with the summary `jira-start` already
printed.

**`AskUserQuestion` caps at 4 option rows; this table has 5.** Pass Spike,
Bounded, Architectural, and Just do it as the 4 explicit options. Do not fold
two rows into one option or drop a row from the table — put **Stop here** in
the question text itself (e.g. "or say stop here for Jira kickoff only") and
rely on `AskUserQuestion`'s automatic free-text "Other" to carry that choice
through. Match the user's free-text answer against **Stop here** the same as
any listed option.

### Recommendation heuristics

Guidance, not configuration. There is no depth config key.

- Issue type Spike, or a description phrased as a question → **Spike**
- Bug with reproduction steps against existing code → **Bounded**
- Acceptance criteria describing a new subsystem or a changed interface others
  depend on → **Architectural**. This reads the ticket, not the working
  directory.
- Chore or single-line description with no acceptance criteria → **Just do it**

### The repo signal is asymmetric

It may confirm **Bounded**: the flow is here, so this is a change to existing
code. It may **never** argue for **Architectural**. "The flow doesn't exist
here" is indistinguishable from standing in the wrong repo. Absence of a flow is
evidence only once you know you are in the right place.

### Inherited unresolved gaps

Under `agile_stance: pragmatic` or `structural`, the gate passes with gaps the
user knowingly left open. Two consequences, and only two:

- **The recommendation has a floor.** An unresolved `FAIL` on
  `acceptance_criteria` means scope is unknown. Unknown scope is not a
  **Just do it**. Floor the recommendation at **Bounded** and say why. All five
  rows stay offered.
- **No write-back is seeded.** The gate already offered to fix these gaps and
  the user declined or deferred. Re-drafting the same amendment now relitigates
  a decision made a minute ago. Report them in one line and stop there.

A gap that planning independently rediscovers is no longer inherited. It is a
finding with evidence from the code. It takes the normal draft-and-confirm path
in Step 7c.

### The ratchet

Depth ratchets one way. When implementation reveals hidden complexity, stop, say
so, and re-elect upward **by asking**. Never infer. Never downgrade. The ratchet
is a reason to re-run the election, not a licence to skip it.

## Step 7b — Design and approval

This skill performs the design step for the elected depth. It does not dispatch
to `superpowers:brainstorming`. That skill would classify the request again on
arrival and ask the user the same question twice.

| Election | Design step here | Then |
| -------- | ---------------- | ---- |
| **Spike** | Probe plan in 2–3 sentences → confirm | Investigate inline, report |
| **Bounded** | Short design in chat → **explicit approval** | Step 7d |
| **Architectural** | Sectioned design → approval → write the spec file | Step 7d |
| **Just do it** | None | Step 7d |
| **Stop here** | None | Stop |

**Bounded's approval is a hard gate.** Presenting the design and starting work
in the same turn skips it. Wait for a yes.

Write an Architectural spec to
`docs/superpowers/specs/YYYY-MM-DD-<PROJ-KEY>-<topic>-design.md` in the working
repo. The issue key goes after the date so **Resume** can find it by glob.

## Step 7c — Jira write-back

Three kinds of write, and at most two in any one run. The plan comment and the
spike findings comment are mutually exclusive, because a single election cannot
produce both. Each write is drafted, shown, and confirmed before it is sent.
None is ever auto-applied, and no amount of "stop asking" changes that.

### Plan comment

Fires **once**, when an approved implementation plan exists. For Architectural
work that is a specific moment: after the plan is written and approved, and
before execution starts. At design-approval time the phase list does not exist
yet, so there is nothing complete to post.

```
Implementation plan (architectural):
1. <phase>
2. <phase>
3. <phase>
Spec: docs/superpowers/specs/<date>-<PROJ-KEY>-<topic>-design.md
Branch: <branch>
```

Skipped for **Just do it** (nothing to report), **Bounded** (the design was
never written down), and **Stop here** (no work happened). If the user abandons
at plan approval, post nothing. The spec file on disk is what Resume needs.

### Spike findings comment

Posted at report time, not plan time. The first line states the disposition. The
report names the next transition:

```
Spike finding: NOT FEASIBLE — <one-line reason>
Detail: <what was tried, what it showed>
Recommend: /jira-workflow:jira-transition PROJ-XXXX Backlog, or close as
won't-do. This issue is still In Progress.
```

A negative spike leaves the board wrong, and that is deliberate. Do not
transition backward. `jira-transition` refuses backward moves because they break
velocity tracking. A work loop has even less standing to rewrite workflow
history. The disposition line states the mismatch where the next reader sees it.

### Acceptance-criteria amendment

Input is the quality checker's `gaps[]` entries with `fixable: true` and
`criterion: acceptance_criteria`, plus anything planning discovered from the
code. Wording comes from each gap's `message` and `fix_hint`, so an amendment
reads like the checker's original complaint.

**Guard: read, then compare.** Re-read the current description before writing:

- Substance already present → report "already amended" and write nothing.
- Absent → show the delta and confirm.
- Ambiguous → show current text and delta side by side; the confirm resolves it.

The read populates the confirm prompt, so it costs no extra round-trip. It
matters because code-informed gaps recur. "AC #3 says 200 but the endpoint
returns 202" is invisible to the checker, so a re-plan would rediscover it and
append a near-duplicate. Waiting for the checker to go quiet is not a guard for
those.

## Step 7d — Implement

### Verify the branch first

`jira-start` only *recommends* the `git checkout -b` command. It does not run
it. Before the first commit:

```bash
git branch --show-current
```

If the current branch does not carry the issue key, create the recommended
branch now. Otherwise this skill commits wherever the user happens to be
standing. That is usually the default branch.

### Detect installed planning skills

```bash
claude plugin list --json | jq -r '.[] | select(.enabled) | .id'
```

Match `superpowers@*` against the result. **Never** glob
`~/.claude/plugins/cache/`. A plugin can be installed on disk but disabled, and
a glob would dispatch into a skill that cannot load. **Never** cache this
result. Probe once per session, because enabling a plugin mid-session must take
effect immediately.

### Router

This skill owns classification. Dispatched skills execute. They do not
re-decide.

| Election | Preferred | Fallback (not installed) |
| -------- | --------- | ------------------------ |
| **Spike** | Runs inline | Same |
| **Bounded** | `superpowers:test-driven-development` | Inline red/green loop |
| **Architectural** | `writing-plans` → `executing-plans` | Inline plan file, same paths → phase loop |
| **Just do it** | Direct edit | Same |
| **Stop here** | Nothing | — |

Write plan files to `docs/superpowers/plans/YYYY-MM-DD-<PROJ-KEY>-<feature>.md`
on both routes. `writing-plans` chooses its own filename. Do not assume the key
survived. Place or rename the file yourself afterward.

### Commit at phase boundaries

Write the trailer yourself. A dispatched skill knows nothing about this plugin.
The commit validator only warns after the fact.

```
<type>(<scope>): <subject>

Jira-Issue: PROJ-XXXX
```

## Step 7e — Test, commit, push

Run the project's tests. Report them green, or state plainly that they fail.
Never report completion without running them.

Then commit, push the branch, and recommend the next action. Pushing is not a
workflow claim. It backs work up and makes the branch fetchable, which the PR
skill's own verification needs. Opening a PR **is** a workflow claim, so do not
open one.

```
Pushed <branch> (<n> commits, tests green).
Next: gh pr create --fill   (or /superpowers:finishing-a-development-branch)
Then: /jira-workflow:jira-pr PROJ-XXXX <url>
```

`jira-pr` records an existing PR rather than creating one, so it cannot be the
immediate next step. Where `superpowers:finishing-a-development-branch` is
installed, dispatch to it instead of printing the `gh` command.

## Resume

Detection order:

1. A plan artifact exists (glob
   `docs/superpowers/{specs,plans}/*-<PROJ-KEY>-*`), or a plan comment is
   already on the issue → offer **continue at phase N** / **re-plan** /
   **abandon plan**. Do not re-elect depth.
2. No artifact, but the branch name carries the issue key or its commits carry
   the trailer → report what was found and offer **continue** / **re-elect
   depth** / **abandon**.

```bash
git branch --show-current
# The base branch is derived, never assumed. A repo whose default branch is
# master, develop, or trunk makes an origin/main comparison fail into an empty
# result, so the trailer search would silently find nothing.
base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
git rev-parse --verify --quiet "$base" >/dev/null 2>&1 || base=origin/main
git log "$base..HEAD" --format="%B" | grep -oE "Jira-Issue:[[:space:]]*[A-Z][A-Z0-9]+-[0-9]+"
```

3. Nothing found → this issue was never started. Say so and run
   `/jira-workflow:jira-start` for it. That skill gates, places the issue in the
   sprint, transitions it, names the branch, and hands back here.

Item 3 above is a **redirect, not a fallthrough**. Planning and writing code for a
never-started issue would skip the Definition-of-Ready gate entirely. That
bypass is what the two-skill split exists to prevent. `jira-start` is the only
entry to starting work. This skill is the only entry to continuing it.

## Common Rationalizations

| Excuse | Reality |
| ------ | ------- |
| "Just plan it, we won't commit anything" | Planning is the work phase. A blocked gate blocks planning too. The gate is not a commit gate. |
| "I know it's not ready — skip the ceremony and build it" | An unready issue routes back to `jira-start`. Bypassing it is the exact hole the split closes. |
| "The spike failed, move it back to Backlog so the board's clean" | Backward transitions break velocity tracking. Post the disposition and let the user run `jira-transition`. |
| "You already pushed, just open the PR" | Opening a PR asserts review-readiness. That is a Definition-of-Done call this skill cannot make. Recommend the command. |
| "Stop asking and just write the acceptance criteria" | Every Jira write is confirmed. A standing "stop asking" is not consent for a specific edit. |
| "You decide the depth, I don't care" | The election is the user's. Restate the recommendation and ask again. Sounding helpful is not a reason to choose for them. |
| "It's a one-line change, skip the election" | **Just do it** is an election row. Offer it and let the user pick it. |
| "Lower the stance for this ticket" | Stance is project-wide config. The gate belongs to `jira-start`. This skill cannot relax it. |
