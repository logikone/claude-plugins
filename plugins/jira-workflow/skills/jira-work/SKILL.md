---
name: jira-work
description: This skill should be used when the user asks to "continue work on PROJ-XXXX", "pick this issue back up", "plan out PROJ-XXXX", "what's next on this ticket", or wants to resume implementation of an issue that is already in progress. Also invoked by jira-start once its quality gate passes.
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write", "Edit", "Skill", "Agent", "ToolSearch", "mcp__jira-workflow__issue_brief"]
---

# jira-work

Read [host instructions](../../references/hosts.md) before running this workflow.

Continue an issue from Jira kickoff into planning and implementation. `jira-start`
owns the Definition-of-Ready gate and hands off here only once that gate passes.
This skill never re-runs the gate and never bypasses it.

The user elects planning depth. This skill owns that classification and does not
hand it to another skill to redo.

## Boundary

- Do not open a pull request. Do not transition the status, forward or backward.
- Work ends at a pushed branch. This skill then recommends the next command.
- Draft every Jira write, show it, and confirm it before you send it.

## Step 7a — Depth election

Skip this load when `jira-start` ran it earlier in this session.
In Claude Code, load the tools before the first Jira call. Send this `ToolSearch` call and the
cloud ID read in one message. See "Before the first Jira call" in
`$JW_ROOT/references/atlassian-connector.md` for the V1 names and a cache miss.

```text
ToolSearch({query: "select:mcp__jira-workflow__issue_brief,AskUserQuestion,mcp__claude_ai_Atlassian_MCP__getJiraIssue,mcp__claude_ai_Atlassian_MCP__editJiraIssue,mcp__claude_ai_Atlassian_MCP__addOrEditJiraIssueComment,mcp__claude_ai_Atlassian_MCP__getAccessibleAtlassianResources"})
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Pass the printed ID as `cloudId` on every Jira call.

Use the Step 1 brief and its `Raw:` path when the `jira-start` handoff names both.
Otherwise, call `issue_brief` with the issue key as `key`.
Report any tool error and stop. After an error, do not retry through a raw `getJiraIssue`.
If `issue_brief` is still missing after the ToolSearch load, call `getJiraIssue` with `fields` set.
On V2, pass `fieldsByKeys: true` with the fallback call.
Pass the `Raw:` path to a script. Never read the file into the conversation.

Use the type, description, acceptance criteria, points, sprint, and links to recommend a planning depth.
For a fallback read, request those fields by name or cached field ID.
Print a short summary and ask the user to choose. In Claude Code, the `ToolSearch` call above loaded `AskUserQuestion`. In Codex, use the host question prompt or chat.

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

**The election is always asked.** Show the recommendation. Never apply it.
Choosing **Stop here** ends the session with the summary `jira-start` already
printed.

**`AskUserQuestion` caps at 4 option rows; this table has 5.** Pass Spike,
Bounded, Architectural, and Just do it as the 4 explicit options. Do not fold
two rows into one option. Do not drop a row from the table. Put **Stop here**
in the question text itself (e.g. "or say stop here for Jira kickoff only").
Rely on the automatic free-text "Other" in `AskUserQuestion` to carry that
choice. Match the user's free-text answer against **Stop here** the same as
any listed option.

### Recommendation heuristics

Treat these as guidance, not configuration. No config key sets the depth.

- Issue type Spike, or a description phrased as a question → **Spike**
- Bug with reproduction steps against existing code → **Bounded**
- Acceptance criteria describing a new subsystem or a changed interface others
  depend on → **Architectural**. This rule reads the ticket, not the working
  directory.
- Chore or single-line description with no acceptance criteria → **Just do it**

### The repo signal is asymmetric

The repo signal may confirm **Bounded**: the flow is here, so this is a change
to existing code. It may **never** argue for **Architectural**. "The flow
doesn't exist here" is indistinguishable from standing in the wrong repo.
Absence of a flow is evidence only once you know you are in the right place.

### Inherited unresolved gaps

Under `agile_stance: pragmatic` or `structural`, the gate passes with gaps the
user knowingly left open. Two consequences follow, and only two:

- **The recommendation has a floor.** An unresolved `FAIL` on
  `acceptance_criteria` means scope is unknown. Unknown scope is not a
  **Just do it**. Floor the recommendation at **Bounded** and say why. Still
  offer all five rows.
- **No write-back is seeded.** The gate already offered to fix these gaps and
  the user declined or deferred. Re-drafting the same amendment now relitigates
  a decision the user made a minute ago. Report the gaps in one line and stop
  there.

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

This step covers three kinds of write, and a run makes at most two. The plan
comment and the spike findings comment are mutually exclusive, because a single
election cannot produce both. Draft each write, show it, and confirm it before
you send it. Never auto-apply a write. No request to "stop asking" changes
that.

### Plan comment

The plan comment fires **once**, when an approved implementation plan exists.
For Architectural work, that moment comes after the plan is written and
approved and before execution starts. At design-approval time the phase list
does not exist yet, so no complete plan exists to post.

```
Implementation plan (architectural):
1. <phase>
2. <phase>
3. <phase>
Spec: docs/superpowers/specs/<date>-<PROJ-KEY>-<topic>-design.md
Branch: <branch>
```

Skip the plan comment for **Just do it** (nothing to report), **Bounded** (the
design was never written down), and **Stop here** (no work happened). If the
user abandons at plan approval, post nothing. The spec file on disk is what
Resume needs.

### Spike findings comment

Post this comment at report time, not plan time. The first line states the
disposition. The report names the next transition:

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

The input is the DoR report's `gaps[]` entries with `fixable: true` and
`criterion: acceptance_criteria`, plus anything planning discovered from the
code. Wording comes from each gap's `message` and `fix_hint`, so an amendment
reads like the check's original complaint.

**Guard: read, then compare.** Before writing, re-read the current description with `issue_brief` and `description: "full"`.

- Substance already present → report "already amended" and write nothing.
- Absent → show the delta and confirm.
- Ambiguous → show current text and delta side by side. The confirm resolves it.

The read fills in the confirm prompt, so it costs no extra round-trip. The
guard matters because code-informed gaps recur. "AC #3 says 200 but the endpoint
returns 202" is invisible to the check, so a re-plan would rediscover it and
append a near-duplicate. Waiting for the check to go quiet does not guard
against such gaps.

## Step 7d — Implement

### Verify the branch first

`jira-start` only *recommends* the `git checkout -b` command. It does not run
it. Before the first commit:

```bash
git branch --show-current
```

If the current branch does not carry the issue key, create the recommended
branch now. Otherwise this skill commits on whatever branch the user is on,
usually the default branch.

### Detect installed planning skills

In Codex, check the active skill catalog for each preferred skill in the
router. Use its inline fallback when the preferred skill is unavailable.
In Claude Code, query the enabled plugins:

```bash
claude plugin list --json | jq -r '.[] | select(.enabled) | .id'
```

Match `superpowers@*` against the result. **Never** glob
`~/.claude/plugins/cache/`. A plugin can be installed on disk but disabled, and
a glob then dispatches into a skill that cannot load. **Never** cache this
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

Run the project's tests. Report them green, or state that they fail.
Never report completion without running them.

Then commit, push the branch, and recommend the next action. Pushing is not a
workflow claim. It backs work up and makes the branch fetchable, which the PR
skill's verification needs. Opening a PR **is** a workflow claim, so do not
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
   already on the issue. Offer **continue at phase N** / **re-plan** /
   **abandon plan**. Do not re-elect depth.
2. No artifact, but the branch name carries the issue key or its commits carry
   the trailer. Report what was found and offer **continue** / **re-elect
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
never-started issue would skip the Definition-of-Ready gate. That
bypass is what the two-skill split exists to prevent. `jira-start` is the only
entry to starting work. This skill is the only entry to continuing it.

## Session length

A long session costs more on every turn, because each turn re-reads the whole
context. Work on one issue per session. Offer the user a checkpoint at the next
natural stopping point in two cases: the `session-size-monitor` hook reports a
large transcript, or the work moves to a different issue.

1. Save the open tasks, the branch, the PR numbers, and the next step with
   `work_state_write`.
2. Tell the user that a fresh session starts cheaper and reads the checkpoint at
   startup.

Offer once for each size step. The user decides when to restart. Never stop work
on your own.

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
