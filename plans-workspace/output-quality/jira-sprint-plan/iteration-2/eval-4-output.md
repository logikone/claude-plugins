# Sprint Planning — DEMOP Sprint 1 (cold start)

**Project:** demo app Platform (DEMOP) | **Stance:** pragmatic | **Scale:** t-shirt

## Step 1 — Current sprint state

No active sprint found. No closed sprints found either — this is a brand-new
team. Proceeding with cold-start handling.

## Step 2 — Backlog fetch

6 issues in `status = Backlog AND sprint is EMPTY`, ordered by priority.

## Step 3 — DoR filter (pragmatic)

All 6 backlog issues are marked **Ready** — every one has a description,
acceptance criteria, story points, an epic link, and an assignee. Nothing
filtered out.

## Step 4 — Capacity estimate

**Cannot compute 3-sprint velocity — no closed sprints found.**

I am not going to invent a velocity number for you. There is no signal to
anchor on. Here are your options:

- **(a) Conservative starter — calibration sprint.** Pick a deliberately
  light load and treat Sprint 1 as a calibration sprint. A reasonable
  illustrative starter for a 3-engineer, 2-week sprint is roughly **15–24
  pts total** (≈5–8 pts/engineer, e.g. one M plus an S per person). This
  is *not* velocity-derived — it is a placeholder to generate a first data
  point. After Sprint 1 closes you will have a real number to plan Sprint 2
  against.
- **(b) Plan by team conversation.** Bring the backlog to the planning
  meeting and let the engineers self-commit per-person. Skip the
  capacity-driven cut entirely for Sprint 1.
- **(c) Re-invoke with `--capacity N`.** If the team already has a number
  in mind (e.g. "we think we can do 20 pts"), run
  `/jira-workflow:jira-sprint-plan --capacity 20 --sprint-name "DEMOP Sprint 1"`
  and I will build the recommendation against that.

Below I have drafted a recommendation against option (a) at the **midpoint
of the illustrative band (~20 pts)** so you have something concrete to react
to. Treat the number as a starter, not a target.

## Step 5 — Sprint recommendation (illustrative — not velocity-derived)

### Proposed DEMOP Sprint 1 (illustrative target: ~20 pts)

| Key      | Summary                                              | Type  | Pts | Priority | Epic    | Assignee        |
|----------|------------------------------------------------------|-------|----:|----------|---------|-----------------|
| DEMOP-100 | Stand up shared CI pipeline for demo-app-platform  | Story |   5 | P1       | DEMOP-1  | ed@example.com  |
| DEMOP-102 | Adopt shared logging convention across platform svcs | Story |   3 | P2       | DEMOP-2  | gus@example.com |
| DEMOP-104 | Set up shared Helm chart base for platform services  | Story |   5 | P2       | DEMOP-2  | fran@example.com|
| DEMOP-101 | Document onboarding runbook for new platform engs    | Task  |   3 | P2       | DEMOP-1  | fran@example.com|
| DEMOP-105 | Investigate Backstage catalog auto-registration      | Spike |   2 | P3       | DEMOP-1  | gus@example.com |

**Total: 18 pts** (illustrative; no velocity baseline exists, so no % of
capacity is meaningful).

**Held back:**
- DEMOP-103 — Add Prometheus scrape target (5 pts, P2, ed). Held to keep
  ed at 5 pts on the calibration sprint and avoid concentrating two infra
  stories on one person before we know throughput.

### Rationale

- **P1 first.** DEMOP-100 (CI pipeline) is the only P1 and is foundational
  for everything else the team will ship — it goes in first.
- **One story per engineer + one shared task + one cheap spike.** Each
  engineer (ed, fran, gus) gets exactly one Story as their primary
  commitment. Fran picks up the runbook task (light) on top of the Helm
  chart work because the runbook is mostly writing. Gus's spike is small
  (2 pts) and de-risks Backstage work in a future sprint.
- **Even-ish per-person load.** ed: 5, fran: 5+3=8, gus: 3+2=5. Fran is
  the heaviest at 8 pts, but the runbook is qualitatively lighter than a
  build-something story.
- **Why stop at 18.** Without a velocity baseline, the priority is to
  *finish* what gets committed so Sprint 2 has a real velocity number to
  plan against. Pulling DEMOP-103 in would push ed to 10 pts and the sprint
  to 23 pts — within the illustrative band but above the midpoint, on a
  team that has never closed a sprint together. Under-loading is the
  correct bias for sprint 1.
- **Epic mix.** 2 issues on DEMOP-1 (foundations), 2 on DEMOP-2
  (observability/platform), 1 spike on DEMOP-1. Reasonable spread.

### Risks / call-outs

- **No velocity signal.** Treat Sprint 1 as a calibration sprint. Whatever
  the team completes becomes the first data point for the rolling
  3-sprint average. Plan Sprint 2 from that number, not from 18.
- **First sprint together.** New team, no shared working agreements yet.
  Real throughput is unknown — be ready to either pull DEMOP-103 in
  mid-sprint if the team is ahead, or cut scope if they are behind. Do
  not treat 18 pts as a commitment in the same way a settled team would.
- **Single P1 with no backup.** If DEMOP-100 (CI pipeline) blocks on
  external dependencies, ed has nothing else loaded. Worth confirming in
  planning that ed has a fallback (likely DEMOP-103, currently held).
- **Fran is the heaviest at 8 pts across two issues in two different
  epics.** Watch for context-switching cost. If it bites, the runbook
  (DEMOP-101) is the easier one to defer.
- **No carryover risk to flag** — there is no prior sprint to carry from.
- **Pragmatic stance — no DoR blockers.** All issues are Ready, so no
  overrides are needed.

## Step 6 — Confirm

Before I write anything to Jira, please pick one:

- **Looks good — create DEMOP Sprint 1 with these 5 issues (18 pts) as a
  calibration sprint.**
- **Change the load** — e.g. add DEMOP-103, drop DEMOP-105, or swap items.
- **Use a different capacity** — re-invoke with `--capacity N`.
- **Skip the recommendation** — plan it live in the planning meeting
  (option b above). I will not write anything.

No Jira writes have been made. Sprint creation and issue assignment will
only happen after you confirm.
