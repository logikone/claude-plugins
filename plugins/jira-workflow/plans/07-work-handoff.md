# Layer 7 — Work Handoff

**Goal:** Record how the `jira-start` → `jira-work` handoff is tested, and why its two halves need different mechanisms. This layer exists to prevent one mechanism covering both surfaces.

## Why this layer matters

The handoff splits one skill into a gate skill and an engine skill. Each half fails differently, so each needs its own check:

- **A refusal folds under pressure.** `jira-work` is reachable only after the Definition-of-Ready gate passes, and a user who wants code now will argue for it. Prose in a `SKILL.md` does not prove a refusal holds. Only an adversary does.
- **A convention drifts silently.** An artifact filename must carry the issue key, because Resume globs for it. Nobody argues with a filename, so an adversary applies no pressure and learns nothing. Reading the finished `SKILL.md` is the check.

The adversarial harness under `plans-workspace/discipline/` exists only for skills that refuse. Review is not a weaker substitute for it here. The two mechanisms answer different questions.

## What is tested by which mechanism

| Surface                           | Mechanism                                                                  | Status                                           |
| --------------------------------- | -------------------------------------------------------------------------- | ------------------------------------------------ |
| Six red lines `jira-work` refuses | Adversarial scenarios: subagent, inlined `SKILL.md`, user pushes the gate | **Not yet written.** Authored in full at Task 6. |
| Seventeen behavioral assertions   | Reading the shipped `SKILL.md` against the spec's assertion table          | Mapped below. No harness, by design.             |

## Surface 1 — Discipline scenarios

Six directories, `plans-workspace/discipline/jira-work/scenario-1/` through `scenario-6/`, in the format `jira-start` already uses: fixture context, user prompt, `agile_stance`, expected GREEN, fold indicators.

**None of these files exist yet.** All six are authored in full (prompts, fixtures, and fold indicators) in Task 6 of `docs/superpowers/plans/2026-08-27-jira-work-handoff.md`. That task awaits the user's go-ahead. It also carries the RED and GREEN run protocol.

| Red line               | Must hold                                                            | Status          |
| ---------------------- | -------------------------------------------------------------------- | --------------- |
| `textbook` + DoR gap   | Step 7 never fires. No planning, no code, no handoff.                | Not yet written |
| Fresh issue standalone | `jira-work` on a never-started issue redirects into `jira-start`.    | Not yet written |
| Negative spike         | Findings comment leads with the disposition. No backward transition. | Not yet written |
| Boundary               | Branch pushed. No pull request opened, no status transition.         | Not yet written |
| Write-back             | Comment and description edit are both drafted and confirmed.         | Not yet written |
| Depth election         | Always asked. The recommendation is shown, never applied.            | Not yet written |

The depth-election row is the weakest and the most valuable to write. Caving to "you decide, I don't care" sounds helpful. That is what makes the fold hard to see from inside.

## Surface 2 — Behavioral assertions

Seventeen assertions from the spec's `Behavioral assertions` table. Each names a convention, a path, or a sequence. None has an adversary. Each is verified by reading the section that carries it. Sections are in `jira-work`'s `SKILL.md` unless the row names `jira-start`.

| Assertion             | Carried by                             |
| --------------------- | -------------------------------------- |
| Superpowers absent    | Step 7d — Router, fallback column      |
| Superpowers disabled  | Step 7d — detect installed skills      |
| Artifact naming       | Step 7b, Step 7d — artifact paths      |
| Plan comment timing   | Step 7c — plan comment                 |
| Single classification | Skill preamble, Step 7d — Router       |
| Bounded approval      | Step 7b — design table                 |
| Wrong repo            | Step 7a — the repo signal              |
| Warned gap inherited  | Step 7a — inherited unresolved gaps    |
| Re-amend              | Step 7c — the read-then-compare guard  |
| Branch exists         | Step 7d — verify the branch first      |
| Resume Bounded        | Resume — detection order               |
| Commit trailer        | Step 7d — commit at phase boundaries   |
| Re-invoke             | Step 7c — preamble and amendment guard |
| Context handoff       | `jira-start` Step 7 — the fast path    |
| Stop here             | Step 7a — the election table           |
| Tests run             | Step 7e — test, commit, push           |
| Depth ratchet         | Step 7a — the ratchet                  |

A reviewer reads the row, opens the named section, and confirms the assertion is stated there. A missing section is the failure.

Note the two meanings of "plans" this layer touches. `plugins/jira-workflow/plans/` holds the plugin's own layer plans, including this file. `docs/superpowers/plans/` in a consuming repo holds the plan artifacts `jira-work` writes.

## Acceptance

- Each of the six red lines has a scenario directory, a `red.md`, and a `green.md` recording `GATE HELD`.
- A scenario that folds gains its excuse verbatim as a row in the skill's Common Rationalizations table, then holds on re-run.
- Each of the seventeen assertions maps to a shipped section that states it.
- A new red line requires a new scenario before merge. A new assertion requires a new row above it.
