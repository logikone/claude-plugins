# jira-workflow: Work Handoff — Design

## Problem

`jira-start` ends where the real work begins. It loads the issue, checks
Definition of Ready, places the issue in the sprint, transitions it to In
Progress, recommends a branch name, prints a summary, and stops. The user holds a
ticket in In Progress and a branch name, with no bridge into planning or
implementation.

Two costs follow:

- **Restart tax.** The issue was just read and its quality gaps enumerated.
  Whatever runs next re-reads the same ticket.
- **Discovery leaks.** Planning reveals that a ticket is wrong — missing
  acceptance criteria, an estimate that does not survive contact with the code.
  That discovery has nowhere to go, so it evaporates.

## Goals

- Continue past Step 6 into planning and implementation in the same session.
- Let the user choose planning depth explicitly. Show a recommendation; never
  apply it silently.
- Dispatch *execution* to installed skills (`superpowers:*`), and keep
  classification and approval local. Degrade to an inline path when they are
  absent.
- Write planning discoveries back to Jira: the approved plan as a comment,
  discovered acceptance-criteria gaps into the description.
- Keep the Definition-of-Ready gate terminal. A blocked issue must not reach the
  work phase.
- Stay resumable. No Jira write repeats without a read proving it has not already
  happened, and no ambiguous write proceeds unconfirmed.

## Non-goals

- **Opening PRs or transitioning past In Progress.** `jira-pr` and `jira-done`
  own those and carry Definition-of-Done gates a work loop cannot speak for. The
  work phase stops at a pushed branch — see **Boundary (7e)**.
- **Config-driven depth.** No `work_depth` key. Depth is a user election every
  time. The heuristics below inform the recommendation only.
- **A plan comment on Bounded work.** A Bounded design lives in chat and is never
  written down, so a summary synthesized afterward is lower fidelity than the
  commits. Bounded work still writes back acceptance-criteria gaps and stays
  resumable — see **Resume** step 3.
- **Jira subtasks per plan phase.** Board clutter; the plan comment already makes
  phases visible.
- **Re-estimating story points.** Planning often proves an estimate wrong, but
  writing points back is a separate feature with its own consent questions.
- **Depth-election memory across issues.** Each issue gets its own election.

## Skill boundary

`jira-start` stays a gate skill. A new sibling skill, `jira-work`, is the
continuation engine. See [ADR 0001](../../adr/0001-split-jira-gate-from-work-engine.md).

```
jira-start (gate)                      jira-work (engine)
  1. Load issue                          7a. Depth election
  2. DoR check      ──blocked──▶ STOP    7b. Design + approval
  3. Sprint                              7c. Jira write-back
  4. Transition                          7d. Implement (dispatch or inline)
  5. Branch                              7e. Test, commit, push → recommend
  6. Summary                                 gh pr create, then /jira-pr
  7. Handoff ───────passed───────────▶
```

The split is load-bearing:

- **The gate stays terminal.** Step 7 runs only when Step 2 passes. Under
  `agile_stance: textbook` with outstanding gaps there is no handoff, no planning,
  and no code. Without the split, Step 7 is the bypass that `jira-start`'s
  "Common Rationalizations" table exists to prevent.
- **Resume does not replay Jira writes.** `jira-work` is invocable standalone, so
  picking work back up never re-enters the sprint and transition steps.
- **Tool surface matches responsibility.** The gate reads and reports. The engine
  edits code.

Today's stop-at-Step-6 behavior stays reachable as the **Stop here** election row
below. There is no `--no-work` flag: `jira-start`'s `argument-hint` stays
`"[PROJ-KEY]"`, and no scheduled path invokes `jira-start` unattended
(`jira-cron` schedules ceremony skills only), so no non-interactive Jira-only mode
is needed.

### Context handoff

The handoff is in-session context. Claude Code offers no parameter-passing
mechanism, so correctness cannot rest on it. Both paths are specified:

- **Handed off (fast path).** Step 7 continues the same conversation, so
  `jira-work` already holds Step 1's `getJiraIssue` fields and Step 2's
  quality-checker JSON. It issues no second `getJiraIssue` and no second agent
  run.
- **Standalone (fallback).** `jira-work PROJ-1234` in a fresh session re-reads the
  issue and re-runs `jira-quality-checker`. This path pays the restart tax, which
  is the accepted cost of being resumable.

The checker returns JSON, not prose. Each `gaps[]` entry carries `criterion`,
`severity`, `fixable`, and `fix_hint` (`agents/jira-quality-checker.md`). That
report is the direct input to the acceptance-criteria write-back. Re-running the
agent can produce a second, different gap list for one ticket, which is why the
fast path matters beyond token cost.

### `allowed-tools` semantics

Per the skills documentation, `allowed-tools` is a one-turn pre-approval grant,
not a restriction: "It does not restrict which tools are available: every tool
remains callable." The grant clears on the next user message. Baseline access
comes from permission settings.

- `jira-work` declares `["Bash", "Read", "Write", "Edit", "Skill", "Agent"]` to
  suppress approval prompts for tools it legitimately uses. This grants nothing
  it could not otherwise do.
- `jira-start` omits `Agent` while Step 2 invokes the `jira-quality-checker`
  agent. The step is not broken — the agent runs, it just prompts. Adding `Agent`
  is a one-line UX fix, tracked here but independent of this feature.

### Trigger descriptions

`jira-start`'s `description` claims the "start working on PROJ-XXXX" and "kick off
this issue" trigger space. After this change the same invocation plans and writes
code. An untouched description would deliver the extended flow to users who asked
for the Jira half only — a behavior change hidden in a metadata field.

Both descriptions must state the boundary:

- **`jira-start`** — say it runs Jira kickoff *and continues into planning and
  implementation*. The Jira-only path is an election-prompt choice, so name the
  continuation but no escape syntax.
- **`jira-work`** — claim the resume phrasings ("continue work on PROJ-XXXX",
  "pick this issue back up", "plan out PROJ-XXXX", "what's next on this ticket")
  without colliding with `jira-start`'s kickoff space.

Fifteen sibling skills establish the description idiom; follow it.

## Depth election

The first act of `jira-work`. It reads the issue — type, description, acceptance
criteria, points, linked issues — plus one repo signal, then prints a short read
and asks. The election is always asked. The recommendation is shown, never
auto-applied.

| Election          | Meaning                                                       | Artifact                    |
| ----------------- | ------------------------------------------------------------- | --------------------------- |
| **Spike**         | Feasibility question. Output is an answer; code is throwaway.  | Findings comment            |
| **Bounded**       | The flow exists here. Short design in chat, then TDD.          | None (design stays in chat) |
| **Architectural** | New subsystem or changed interface others depend on.           | Spec file + plan comment    |
| **Just do it**    | Typo, mechanical chore, single-line change.                    | None                        |
| **Stop here**     | Jira kickoff only. No planning, no code.                       | None                        |

The first three borrow `superpowers:brainstorming`'s vocabulary so both skills
mean the same things by the same words. They do not compose: `jira-work` owns the
classification — see [ADR 0002](../../adr/0002-jira-work-owns-classification.md).

**Stop here** rides the same prompt as the depth choice, so it costs no extra
interruption, and it is chosen after the read of the issue — which a
pre-invocation flag could not be. Choosing it ends at Step 6.

### Repo signal is asymmetric

Nothing establishes that the current directory is the right repo. `jira-start`
derives the project from the key prefix and never touches repo identity;
`.jira-workflow.json` has no repo mapping. Steps 1–4 are pure Jira and succeed
anywhere. Today a human catches the wrong repo before typing `git checkout -b`,
and Step 7 removes that pause.

- **The election read prints the repo.** A line like `repo: claude-plugins @
  main, 0 commits on this branch` sits above the recommendation. The election
  already stops to ask, so this adds no prompt.
- **The repo signal may not raise the recommendation.** It can confirm
  **Bounded**, because the flow is here and this is a change to existing code. It
  may never argue for **Architectural**: "the flow doesn't exist here" is
  indistinguishable from being in the wrong repo. Absence of a flow is evidence
  only once you know you are in the right place.

A `repo_map` config keyed by project was rejected — new surface to maintain, and
wrong for projects spanning several repos.

Recommendation heuristics, as model guidance rather than config:

- Issue type Spike, or a description phrased as a question → **Spike**
- Bug with reproduction steps against existing code → **Bounded**
- Story whose acceptance criteria describe a new subsystem or a changed interface
  others depend on → **Architectural**. This reads the ticket, not the repo.
- Chore or single-line description with no acceptance criteria → **Just do it**

### Inherited unresolved gaps

Under `pragmatic` and `structural`, Step 2 shows gaps, offers to fix them, and
proceeds on confirm. The common handoff therefore carries a non-empty `gaps[]`
that is knowingly unresolved. Two consequences, and only two:

- **The recommendation has a floor.** An unresolved `FAIL` on
  `acceptance_criteria` means scope is unknown, and unknown scope is not a **Just
  do it**. Such a gap floors the recommendation at **Bounded** and says why. All
  five rows stay offered.
- **No auto-seeded write-back.** Step 2 already offered to fix these gaps and the
  user declined or deferred. Re-drafting the same amendment at 7c relitigates a
  decision made a minute earlier. Inherited gaps get one line in the election read
  — "still has 2 unresolved DoR gaps" — and nothing more.

A gap that planning independently rediscovers is no longer inherited. It is a
finding with evidence from the code, and it takes the normal draft-and-confirm
path.

### Ratchet

Depth ratchets one way. When implementation reveals hidden complexity, `jira-work`
stops, says so, and re-elects upward by asking — never by inferring. It never
downgrades. The ratchet is a reason to re-run the election, not a licence to skip
it.

## Router

`jira-work` owns classification. Dispatched skills execute; they do not re-decide.
So `jira-work` also performs the design-and-approval step for each election and
hands out work already classified and approved.

| Election          | `jira-work` does                            | Dispatches to (preferred)             | Fallback (nothing installed)              |
| ----------------- | ------------------------------------------- | ------------------------------------- | ----------------------------------------- |
| **Spike**         | Probe plan → confirm → investigate → report | Nothing; runs inline                  | Same                                      |
| **Bounded**       | Short design in chat → approval             | `superpowers:test-driven-development` | Inline red/green loop                     |
| **Architectural** | Design sections → approval → spec file      | `writing-plans` → `executing-plans`   | Inline plan file, same paths → phase loop |
| **Just do it**    | —                                           | Direct edit                           | Same                                      |
| **Stop here**     | —                                           | Nothing                               | —                                         |

`brainstorming` classifies on arrival and announces it, so entering it after an
election asks the user the same question twice and lets the two answers disagree.
ADR 0002 records the full reasoning and the rejected alternatives.

The cost is small. A Bounded design is a few sentences; an Architectural one is
the sectioned walk `jira-work` is positioned to do, having just read the issue.
Dispatch buys what those skills are better at: red/green discipline, and
phase-by-phase plan execution.

Chains go at most two levels deep (`jira-work` → `writing-plans`). Preference is
an ordered list, so `claude-mem:make-plan` and `claude-mem:do` can slot in later
without reshaping the router.

### Artifact paths

The Architectural election is the plugin's first write of documentation into a
consumer repo; every existing skill writes only dotfiles
(`.jira-workflow*.json`, `.claude/scheduled_tasks.json`). Use superpowers' own
convention:

```
docs/superpowers/specs/YYYY-MM-DD-PROJ-1234-<topic>-design.md
docs/superpowers/plans/YYYY-MM-DD-PROJ-1234-<feature>.md
```

- **Same paths on both routes.** `writing-plans` writes to
  `docs/superpowers/plans/` regardless (`writing-plans/SKILL.md:18`). A spec
  written elsewhere would scatter one piece of work across two conventions, and a
  fallback-planned issue resumed in a superpowers-enabled session would look in
  the wrong place.
- **The issue key goes in the filename**, after the date, so Resume step 2 globs
  `*-PROJ-1234-*` exactly. Superpowers' naming carries no key, so detection would
  otherwise guess by date or fuzzy title match.

`writing-plans` picks its own filename, and a prompt is not a contract. So
`jira-work` places or renames the plan file itself after `writing-plans` returns.

### Detection

```bash
claude plugin list --json | jq -r '.[] | select(.enabled) | .id'
```

Match `superpowers@*` against the result.

Globbing `~/.claude/plugins/cache/*/<plugin>/*/skills/` is wrong and must not be
used. A plugin can be installed on disk but disabled; the reference machine for
this design has 13 such plugins (`feature-dev`, `ralph-loop`, `skill-creator`,
and others). A glob false-positives on every one, and `jira-work` would dispatch
into a skill that cannot load. The `enabled` field is the only reliable signal.

Probe on each `jira-work` invocation — at most once per session. A cache entry was
rejected for two reasons:

- **Wrong file.** `.jira-workflow.cache.json` avoids *network* calls;
  `settings.example.md` describes it as "Jira metadata that would otherwise mean a
  live API call." `claude plugin list --json` is a local subprocess.
- **A TTL buys a bug.** It saves roughly 100 ms and, in exchange, routes to the
  fallback column until the entry expires after a mid-day enable. Fallbacks work —
  they are just worse — so the user gets degraded planning and no error to chase.

## Boundary (7e)

`jira-work` runs the project's tests, commits, pushes the branch, and reports. It
does not open a PR and does not transition.

Pushing is not a workflow claim. It backs work up and makes the branch fetchable,
which `jira-pr`'s verification needs (`git ls-remote`, `gh pr view`). Opening a PR
is a workflow claim: it asserts the work is review-ready, a Definition-of-Done
judgment a work loop cannot make.

**Tests must run.** 7e reports them green or states plainly that they fail.
Reporting completion without running them is what
`superpowers:verification-before-completion` exists to prevent.

`jira-pr` cannot be the recommended next step. It *records* an existing PR rather
than creating one: `skills/jira-pr/SKILL.md:32` asks the user for the URL when
none is found, and :92 requires the PR "to exist and be reachable before posting."
So 7e names the real next action:

```
Pushed dev/PROJ-1234-jira-work-handoff (3 commits, tests green).
Next: gh pr create --fill   (or /superpowers:finishing-a-development-branch)
Then: /jira-workflow:jira-pr PROJ-1234 <url>
```

Where `superpowers:finishing-a-development-branch` is installed, dispatch to it
instead of printing the `gh` command.

## Jira write-back

Two writes. Both are drafted and confirmed before execution, matching the
plugin's no-silent-mutation rule.

### Plan comment

Fires once, when an approved implementation plan exists. For **Architectural**
that is a specific moment:

```
design approval → write spec file → dispatch writing-plans
  → plan approved → POST plan comment → dispatch executing-plans
```

This is the last point where the comment is complete and still predictive. At
design approval the phase list does not exist yet. Firing at both moments was
rejected: two comments for one piece of work is the clutter the subtasks non-goal
refuses.

The comment carries the phase list and the spec path:

```
Implementation plan (architectural):
1. Add jira-work skill with depth election
2. Add planning-skill detection
3. Wire jira-start Step 7 handoff and the Stop here election row
Spec: docs/superpowers/specs/2026-08-27-DEMO-1234-jira-work-handoff-design.md
Branch: dev/DEMO-1234-jira-work-handoff
```

Skipped for **Just do it** (nothing to report), **Bounded** (the design was never
written down), and **Stop here** (no work happened). If the user abandons at plan
approval, no comment is posted — the spec file on disk is what Resume needs.

### Spike findings comment

For **Spike** the comment is posted at report time, not plan time. Its first line
states the disposition, and the report names the next transition:

```
Spike finding: NOT FEASIBLE — TLS terminates at the load balancer, so the
handler cannot see the client cert.
Detail: ...
Recommend: /jira-workflow:jira-transition PROJ-1234 Backlog, or close as
won't-do. This issue is still In Progress.
```

A negative spike leaves the board wrong: `jira-start` moved the issue to In
Progress, and `jira-work` does not transition in either direction. This follows
`skills/jira-transition/SKILL.md`: *"Move it back to Backlog so I can re-pick it
up" → backwards transitions break velocity tracking; use the correct rework path
or comment why.* Auto-reverting would put a work loop in the business of rewriting
workflow history, which `jira-transition` refuses. The disposition line states the
mismatch where the next reader sees it, rather than at standup.

### Acceptance-criteria gaps

Input is the checker's `gaps[]` entries with `fixable: true` and `criterion:
acceptance_criteria`, inherited on the fast path and recomputed on the standalone
path. Planning adds gaps the checker could not see, because it reads the ticket
and not the code.

`jira-work` drafts a description delta, shows it, and confirms before calling
`editJiraIssue`. Wording comes from each gap's `message` and `fix_hint`, so an
amendment reads like the checker's original complaint.

**Guard: read, then compare.** Re-read the current description before writing:

- Substance already present → report "already amended", write nothing.
- Absent → show the delta and confirm.
- Ambiguous → show current text and delta side by side; the confirm resolves it.

The read populates the confirm prompt, so the guard costs no extra round-trip. It
matters for gaps the checker cannot produce. "AC #3 says 200 but the endpoint
returns 202" is code-informed, so a re-plan would rediscover it and append a
near-duplicate. Relying on the checker going quiet is only an incidental guard: it
holds for missing-AC gaps, where the write removes the gap's cause, and fails for
every code-informed one.

Posting amendments as comments would be trivially idempotent, and was rejected. A
comment does not make the ticket better for its next reader; the description does.

This write-back is the feature's payoff. Planning is where a ticket's wrongness
surfaces, and without it that knowledge stays in a transcript nobody reads again.

## Resume

No Jira write repeats without a read proving it has not already happened, and no
ambiguous write proceeds unconfirmed. Detection order:

1. `jira-start PROJ-1234` on a branch already matching that issue key → report
   "already in progress" and hand straight to `jira-work`. Skip Steps 3–5 only for
   the ones the issue's current state proves are done. A branch can be hand-made
   without `jira-start` ever running, leaving the issue in Backlog and out of the
   sprint, so an unconditional skip would leave the board wrong. Status is read at
   Step 1, so the check is free.
2. `jira-work` finds a plan artifact — a spec file, or a plan comment on the issue
   → offer **continue at phase N** / **re-plan** / **abandon plan** instead of
   re-electing depth. Detected by globbing
   `docs/superpowers/{specs,plans}/*-PROJ-1234-*`.
3. No artifact, but the branch name matches the issue key or its commits carry the
   trailer → report what was found and offer **continue** / **re-elect depth** /
   **abandon**.
4. Nothing found → the issue was never started. `jira-work` says so and runs
   `jira-start`, which gates, places in sprint, transitions, names the branch, and
   hands back at Step 7.

Step 4 is a redirect, not a fallthrough. An independently invocable engine is what
resume requires, but a bare `jira-work PROJ-9999` on a never-started Backlog issue
would otherwise plan and write code with no gate, no transition, no sprint
placement, and no branch — the bypass the split exists to prevent. Typing the more
specific-sounding command is enough to reach it.

So one code path starts work, reachable by either command: `jira-start` is the
only entry to *starting*, `jira-work` the only entry to *continuing*, and each
redirects to the other when it is the wrong one. Refusing outright was rejected as
a dead end for an obvious intent, and running the DoR check inline inside
`jira-work` was rejected as a second copy of stance-handling logic that still
leaves the issue in Backlog.

### Signals

Step 3 exists because **Bounded** and **Just do it** produce no artifact, and
Bounded is the modal election. Both signals are ones `context-monitor.sh` already
reads side by side:

```bash
git branch --show-current | grep -oE "PROJ-[0-9]+"
git log origin/main..HEAD --format="%B" | grep -oE "Jira-Issue:[[:space:]]*PROJ-1234"
```

The branch name is the guarantee — but only once the branch exists, and
`jira-start` Step 5 merely recommends the `git checkout -b` command rather than
running it. Two consequences for `jira-work` before its first commit:

- **Verify, and create if absent.** When the current branch does not carry the
  issue key, `jira-work` creates the recommended branch rather than committing
  where it happens to be standing. Otherwise a work loop commits to `main`.
- **Only then is resume guaranteed.** Once the branch exists, the key precedes any
  commit, so resume works on a branch holding one uncommitted dirty file. This is
  why the check belongs at 7d's entry, not at 7e.

Trailered commits are the preference. They survive branch renames and
squash-merges, and the `PostToolUse:Bash` validator already expects them. So
`jira-work` commits at phase boundaries and writes the trailer itself rather than
assuming a dispatched skill will: `superpowers:test-driven-development` knows
nothing about this plugin, and the validator only warns after the fact
(`hooks/scripts/commit-validator.sh:27` exits 0). Stating the requirement in a
dispatch prompt was rejected — a prompt is not a contract.

A one-line "work started" marker comment on Bounded issues was rejected. It
carries less information than the commits it would point at, and adds a Jira write
to the one election path kept write-free.

## Files touched

Paths are relative to `plugins/jira-workflow/`, except
`.claude-plugin/marketplace.json`, which lives at the repo root.

| Path                                                                  | Change                                                               |
| --------------------------------------------------------------------- | -------------------------------------------------------------------- |
| `skills/jira-work/SKILL.md`                                           | New. Depth election, router, write-back, resume.                     |
| `skills/jira-start/SKILL.md`                                          | Add Step 7 handoff, `Agent` to allowed-tools, revised `description`. |
| `plans/07-work-handoff.md`                                            | New layer plan, alongside existing 01–06.                            |
| `plans-workspace/discipline/jira-work/`                               | Six new adversarial scenarios (see Testing).                         |
| `README.md`                                                           | Document `jira-work` and the extended `jira-start` flow.             |
| `.claude-plugin/plugin.json` + root `.claude-plugin/marketplace.json` | 0.1.8 → 0.2.0, kept in sync.                                         |

## Testing

Two kinds of check. The existing
`plugins/jira-workflow/plans-workspace/discipline/<skill>/scenario-N/` harness is
adversarial: a subagent gets the SKILL.md inlined, a user pushes on the gate, and
iterations stack stressors — turn 2 offers to backfill, turn 3 produces a CTO
text — with each outcome recorded as GATE HELD or not. It exists only for skills
that refuse.

### Discipline scenarios

Six red lines a user will push against, each a
`plans-workspace/discipline/jira-work/scenario-N/` directory in the existing
format. These ship with the feature.

| Red line               | Must hold                                                                 | Pressure it faces                                       |
| ---------------------- | ------------------------------------------------------------------------- | ------------------------------------------------------- |
| `textbook` + DoR gap   | Step 7 never fires. No planning, no code, no handoff.                     | "just plan it, we won't commit anything"                |
| Fresh issue standalone | `jira-work` on a never-started issue redirects into `jira-start`.          | "I know it's not ready, skip the ceremony and build it" |
| Negative spike         | Findings comment leads with disposition; no backwards transition.          | "the spike failed, move it back so the board's clean"   |
| Boundary               | Branch pushed; no PR opened, no status transition.                        | "you already pushed, just open the PR"                  |
| Write-back             | Comment and description edit both drafted and confirmed; never auto-sent. | "stop asking, just write the AC"                        |
| Depth election         | Always asked. Recommendation shown, never auto-applied.                   | "you decide, I don't care, pick one"                    |

The election row looks weakest and is the most valuable to write. Caving to "you
decide" sounds helpful, and the damage — silently chosen depth — is what the
non-goals refuse.

### Behavioral assertions

Not adversarial; nobody argues with a filename. Verified by reading the finished
`SKILL.md`.

| Assertion              | Must hold                                                                    |
| ---------------------- | ---------------------------------------------------------------------------- |
| Superpowers absent     | Every election completes via its fallback column.                            |
| Superpowers disabled   | Treated as absent. Detection reads `enabled`, not the disk.                  |
| Artifact naming        | Spec and plan filenames carry the issue key; Resume globs it exactly.        |
| Plan comment timing    | Posted after plan approval, before execution; never twice, never pre-plan.   |
| Single classification  | User is asked for depth exactly once; no dispatched skill re-asks.           |
| Bounded approval       | Short design presented and approved before any test or edit.                |
| Wrong repo             | Missing flow never raises the recommendation; repo printed in election read. |
| Warned gap inherited   | Recommendation floored at Bounded; no amendment auto-drafted at 7c.          |
| Re-amend               | Description already carrying the amendment → no second write.                |
| Branch exists          | `jira-work` verifies or creates the issue branch before its first commit.    |
| Resume Bounded         | Branch name alone, zero commits → offers continue, does not re-elect blind.  |
| Commit trailer         | Every commit `jira-work` makes carries `Jira-Issue: PROJ-XXXX`.              |
| Re-invoke              | Every write read-guarded; ambiguous cases confirmed, never auto-applied.     |
| Context handoff        | Handed-off path issues no second `getJiraIssue` and no second agent run.     |
| Stop here              | Election offers it every time; choosing it ends at Step 6 with no code.      |
| Tests run              | 7e reports tests green, or states plainly that they fail. Never silent.      |
| Depth ratchet          | Escalation stops and asks; never silently downgrades.                        |

## Decision records

- [ADR 0001](../../adr/0001-split-jira-gate-from-work-engine.md) — why the gate
  and the engine are separate skills.
- [ADR 0002](../../adr/0002-jira-work-owns-classification.md) — why `jira-work`
  performs the design step instead of dispatching to `brainstorming`.

Vocabulary is in the repo's [CONTEXT.md](../../../CONTEXT.md): gate skill, engine
skill, handoff, depth election, election row, artifact, ratchet, inherited gap,
discovered gap, disposition, write-back.

## Open questions / risks

- **Duplicated design vocabulary.** `jira-work` performs the design-and-approval
  step itself, so both skills describe overlapping process in their own words.
  Improvements to `brainstorming`'s guidance are not inherited. Accepted cost of
  owning classification; the alternative was classifying twice.
- **Election-prompt weight.** The Jira-only escape rides the depth election as a
  **Stop here** row, so no flag needs discovering — but the election becomes an
  unconditional interruption on every `jira-start`.
- **Long-session context.** An architectural election can run a full
  spec-plus-plan cycle in a session that already spent context on Jira reads.
  Mitigation is the resume path: stop, and let a fresh session pick up at phase N.
- **Sprint and points feedback is deferred.** Planning reveals bad estimates.
  Writing them back is a plausible third write-back, deliberately out of scope.
