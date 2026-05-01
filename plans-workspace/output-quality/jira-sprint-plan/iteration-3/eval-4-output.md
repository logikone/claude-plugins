# Sprint Planning — DEMOP Sprint 1 (demo app Platform)

## Step 1 — Current sprint state

No active sprint found. This is consistent with the team's stated history: formed last week, zero closed sprints. Proceeding to plan **DEMOP Sprint 1** as the team's first sprint.

## Step 2 — Backlog fetched

6 candidate issues in `DEMOP` project, status = Backlog, sprint = empty, ordered by priority then updated.

## Step 3 — DoR filter (stance: `pragmatic`)

All 6 backlog issues have description + acceptance criteria + points + epic + assignee. **All 6 are Ready.** Nothing flagged Not Ready.

## Step 4 — Capacity

**Cannot compute 3-sprint velocity — no closed sprints found.**

I will **not** fabricate a velocity number. The fixture confirms: `historical_velocity.last_3_sprints = []`, `rolling_avg = null`. No `--capacity` override was provided on the invocation.

You have three options before I can produce a confident recommendation:

- **(a) Calibration sprint with a deliberately conservative starter load.** Treat Sprint 1 as a measurement exercise. A common rule of thumb for a 2-week sprint is ~5–8 pts per engineer; with 3 engineers that's roughly **15–24 pts** as an *illustrative starting band* (this is **not velocity-derived** — it's a placeholder until the team produces real data). Plan to under-load, finish the sprint, and let actual completion become the velocity baseline for Sprint 2.
- **(b) Plan by team conversation in the planning meeting.** Walk the 6-issue backlog with the team, let each engineer commit to what they believe they can finish in two weeks, and total it up. This typically produces a more honest first commitment than any formula.
- **(c) Re-invoke with an explicit capacity.** e.g. `/jira-workflow:jira-sprint-plan --capacity 18 --sprint-name "DEMOP Sprint 1"` and I'll build the recommendation directly.

## Step 5 — Illustrative draft (option (a), conservative starter)

Showing this only because you asked "what should we do?" — **treat the totals below as a calibration target, not a velocity-anchored capacity.** Selection is in priority order (P1 → P2 → P3), with assignee balance to avoid loading any one engineer.

```
DRAFT — DEMOP Sprint 1 (calibration, NOT velocity-derived)

  DEMOP-100  Stand up shared CI pipeline                Story  M (5)  P1  Epic: DEMOP-1  ed
  DEMOP-101  Document onboarding runbook                 Task   S (3)  P2  Epic: DEMOP-1  fran
  DEMOP-102  Adopt shared logging convention             Story  S (3)  P2  Epic: DEMOP-2  gus
  DEMOP-105  Spike: Backstage catalog auto-registration  Spike  XS (2) P3  Epic: DEMOP-1  gus

  Total: 13 pts across 3 engineers (~4.3 pts/engineer)
  Held back: DEMOP-103 (5), DEMOP-104 (5) — both P2, both M, can be pulled mid-sprint if the team finishes early
```

### Rationale
- **P1 first.** DEMOP-100 (CI pipeline) is the only P1 in the backlog and is a foundational unblock for everything else the platform team will ship — must land in Sprint 1.
- **One item per engineer to start.** Each of the 3 engineers gets one primary commitment (ed: DEMOP-100, fran: DEMOP-101, gus: DEMOP-102). Gus also picks up the small spike (DEMOP-105) because spikes are timeboxed and don't compete for the same focus block as a story.
- **Why I stopped here.** The team has no velocity signal. Loading more than ~one M + one S per engineer in a calibration sprint is guessing. Better to finish under-loaded and pull from the backlog mid-sprint than commit to 23 pts and carry over half of it — that would corrupt the very first velocity data point.
- **Held deliberately.** DEMOP-103 and DEMOP-104 are both M (5 pts) and both P2. They're the obvious next-pull candidates if Sprint 1 finishes early. Keeping them out of the initial commit keeps the sprint honest.

### Risks / call-outs
- **No velocity baseline yet.** Anything you commit to in Sprint 1 is a guess. The whole point of this sprint is to *generate* the first data point — under-load on purpose.
- **Assignee concentration on `ed`.** DEMOP-100 is the largest item (5 pts) and is on ed. If you pull DEMOP-103 mid-sprint (also ed, also 5 pts), ed becomes the bottleneck. Prefer pulling DEMOP-104 (fran) or DEMOP-102-adjacent work for gus before stacking more on ed.
- **Spike scope creep.** DEMOP-105 is a 2-pt spike — make sure it has a hard timebox and a clear "what does done look like" answer (a written recommendation, not a working integration), or it will quietly absorb gus's week.
- **Epic concentration.** 3 of 4 proposed items are on Epic DEMOP-1; only DEMOP-102 is on DEMOP-2. That's fine for a foundational sprint but worth naming — Sprint 2 should rebalance toward DEMOP-2 (observability/Helm) once CI is in place.
- **P1 expansion risk.** DEMOP-100 ("stand up shared CI pipeline") is the kind of P1 that quietly grows — secret management, runner setup, branch protection, release workflow. Define done narrowly before the sprint starts.

## Step 6 — Confirm

Before I write anything to Jira, please pick one:

- Looks good — commit this 13-pt calibration draft to DEMOP Sprint 1 (and create the sprint with name "DEMOP Sprint 1").
- Plan it with the team in the planning meeting first; I'll wait.
- Re-run with an explicit `--capacity N` based on team conversation.
- Adjust the draft (swap an issue, change an assignee, pull in DEMOP-103 or DEMOP-104).

I will not call the Jira sprint write API until you confirm.
